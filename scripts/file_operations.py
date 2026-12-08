"""Reviewed local filesystem batches with exclusive publication and a journal.

All source/destination conflict checks precede the batch. Intermediate failure
attempts reverse operations; recovery refuses to overwrite external changes.
Deletion and copy undo retain items in a private same-filesystem journal directory.
"""
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import stat
import sys
import uuid
from lsp_transport import publish, scheme

cancelled = False


def cancel(_signum, _frame):
    global cancelled
    cancelled = True


def check_cancel():
    if cancelled:
        raise InterruptedError("File operation cancelled")


def rename_exclusive(source, target):
    library = ctypes.CDLL(None, use_errno=True)
    if sys.platform == "darwin":
        function = library.renamex_np
        function.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
        result = function(os.fsencode(source), os.fsencode(target), 4)  # RENAME_EXCL
    elif sys.platform.startswith("linux"):
        function = library.renameat2
        function.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        result = function(-100, os.fsencode(source), -100, os.fsencode(target), 1)  # RENAME_NOREPLACE
    else:
        raise OSError(errno.ENOTSUP, "Exclusive rename is not supported on this platform")
    if result:
        number = ctypes.get_errno()
        raise OSError(number, os.strerror(number), str(target))


def exists(path):
    return os.path.lexists(path)


def snapshot(path, budget=None):
    check_cancel()
    budget = budget if budget is not None else [0, 0]
    budget[0] += 1
    if budget[0] > 50000:
        raise ValueError("File tree exceeds the 50000-entry review limit")
    path = Path(path)
    before = path.lstat()
    identity = [before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns, before.st_ctime_ns, stat.S_IMODE(before.st_mode)]
    if stat.S_ISLNK(before.st_mode):
        result = dict(kind="link", identity=identity, target=os.readlink(path))
    elif stat.S_ISREG(before.st_mode):
        digest = hashlib.sha256()
        descriptor = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
        with os.fdopen(descriptor, "rb") as stream:
            opened = os.fstat(stream.fileno())
            if (opened.st_dev, opened.st_ino) != (before.st_dev, before.st_ino):
                raise ValueError("Source changed while opening it")
            while True:
                check_cancel()
                data = stream.read(1024 * 1024)
                if not data:
                    break
                budget[1] += len(data)
                if budget[1] > 2 * 1024 ** 3:
                    raise ValueError("File review exceeds the 2 GiB scan limit")
                digest.update(data)
        result = dict(kind="file", identity=identity, digest=digest.hexdigest())
    elif stat.S_ISDIR(before.st_mode):
        result = dict(kind="directory", identity=identity,
                      children={entry.name: snapshot(entry, budget) for entry in sorted(path.iterdir())})
    else:
        raise ValueError(f"Special filesystem nodes are not supported: {path}")
    after = path.lstat()
    if identity != [after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns, after.st_ctime_ns, stat.S_IMODE(after.st_mode)]:
        raise ValueError(f"Source changed while being reviewed: {path}")
    return result


def same_content(a, b):
    if a["kind"] != b["kind"] or a["identity"][5] != b["identity"][5]:
        return False
    if a["kind"] == "file":
        return a["digest"] == b["digest"]
    if a["kind"] == "link":
        return a["target"] == b["target"]
    return a["children"].keys() == b["children"].keys() and all(same_content(a["children"][name], b["children"][name]) for name in a["children"])


def owned_state(path, expected):
    if not exists(path):
        return False
    actual = snapshot(path)
    return actual["identity"][:2] == expected["identity"][:2] and same_content(actual, expected)


def save_plan(path, plan):
    temporary = path.with_suffix(".json.tmp")
    with temporary.open("w", encoding="utf-8") as stream:
        json.dump(plan, stream, ensure_ascii=False)
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(path)
    descriptor = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def prepare(request, folder):
    folder = folder.resolve()
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    action = request["action"]
    if action not in ("copy", "rename", "delete", "chmod"):
        raise ValueError("Unsupported file action")
    sources = [Path(os.path.abspath(path)) for path in request["sources"]]
    if not sources or len(sources) > 1000 or len(set(sources)) != len(sources):
        raise ValueError("Choose 1..1000 unique source paths")
    if any(source == other or source in other.parents for source in sources for other in sources if source != other):
        raise ValueError("Selected sources must not contain each other")
    destination = Path(request["destination"]).absolute() if action in ("copy", "rename") else None
    if len(sources) > 1 and destination is not None and not destination.is_dir():
        raise ValueError("Multiple sources require an existing destination directory")
    mode = request.get("mode")
    if action == "chmod" and (not isinstance(mode, int) or not 0 <= mode <= 0o7777):
        raise ValueError("Invalid octal permissions")
    rows = []
    for index, source in enumerate(sources):
        check_cancel()
        if source == folder or source in folder.parents:
            raise ValueError("An operation cannot move its own journal directory")
        state = snapshot(source)
        target = destination / source.name if destination is not None and destination.is_dir() else destination
        if target is not None and (target == source or any(parent == source for parent in target.parents)):
            raise ValueError("Destination is inside the source")
        if target is not None and (exists(target) or not target.parent.is_dir()):
            raise ValueError(f"Destination exists or its parent is unavailable: {target}")
        if state["identity"][0] != folder.stat().st_dev or target is not None and target.parent.stat().st_dev != folder.stat().st_dev:
            raise ValueError("This journaled operation requires source, destination and state on the same filesystem")
        if action == "chmod":
            if state["kind"] == "link":
                raise ValueError("Changing symlink permissions is not supported")
            required = 0o500 if state["kind"] == "directory" else 0o400
            if mode & required != required:
                raise ValueError("Journaled permissions must retain owner read access and directory traversal for verification/undo")
        rows.append(dict(source=str(source), destination=str(target) if target else None, before=state,
                         backup=str(folder / f"retained-{index}"), stage=str(folder / f"stage-{index}"), phase="reviewed"))
    targets = [row["destination"] for row in rows if row["destination"]]
    if len(set(targets)) != len(targets):
        raise ValueError("More than one source maps to the same destination")
    plan = dict(version=1, token=uuid.uuid4().hex, action=action, mode=mode, rows=rows, state="preview")
    path = folder / "plan.json"
    save_plan(path, plan)
    return path, plan


def load_plan(path):
    path = Path(path).resolve()
    plan = json.loads(path.read_text(encoding="utf-8"))
    if plan.get("version") != 1 or not isinstance(plan.get("rows"), list):
        raise ValueError("Unknown file-operation journal")
    if plan.get("action") not in ("copy", "rename", "delete", "chmod") or not 1 <= len(plan["rows"]) <= 1000:
        raise ValueError("Invalid journal action or source count")
    for row in plan["rows"]:
        if row.get("phase") not in ("reviewed", "intent", "done", "undo-intent", "undone"):
            raise ValueError("Invalid journal phase")
        if not Path(row["source"]).is_absolute() or row.get("destination") is not None and not Path(row["destination"]).is_absolute():
            raise ValueError("Journal paths must be absolute")
        for key in ("backup", "stage"):
            if Path(row[key]).parent.resolve() != path.parent:
                raise ValueError("Journal retained paths must belong to its private directory")
    return plan


def stage_copy(source, stage, expected):
    if exists(stage):
        raise ValueError("Staging path already exists")
    if expected["kind"] == "directory":
        shutil.copytree(source, stage, symlinks=True)
    elif expected["kind"] == "link":
        os.symlink(os.readlink(source), stage)
    else:
        shutil.copy2(source, stage, follow_symlinks=False)
    state = snapshot(stage)
    if not same_content(state, expected):
        raise ValueError("Staged copy differs from the reviewed source")
    return state


def chmod_owned(path, expected, mode):
    descriptor = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    try:
        current = os.fstat(descriptor)
        if [current.st_dev, current.st_ino] != expected["identity"][:2]:
            raise ValueError("Permission target changed")
        os.fchmod(descriptor, mode)
    finally:
        os.close(descriptor)


def apply(path, fail_after=None):
    path = Path(path)
    plan = load_plan(path)
    if plan["state"] != "preview":
        raise ValueError("Make a fresh file-operation preview")
    for row in plan["rows"]:
        if snapshot(row["source"]) != row["before"] or row["destination"] and exists(row["destination"]) or exists(row["backup"]) or exists(row["stage"]):
            raise ValueError("A reviewed source/destination changed; nothing applied")
    plan["state"] = "applying"
    save_plan(path, plan)
    try:
        for index, row in enumerate(plan["rows"]):
            check_cancel()
            if fail_after is not None and index == fail_after:
                raise RuntimeError("Injected intermediate failure")
            action = plan["action"]
            if snapshot(row["source"]) != row["before"]:
                raise ValueError("Source changed during batch")
            if action == "copy":
                row["staged"] = stage_copy(row["source"], row["stage"], row["before"])
            row["phase"] = "intent"
            save_plan(path, plan)
            if action == "copy":
                rename_exclusive(row["stage"], row["destination"])
            elif action == "rename":
                rename_exclusive(row["source"], row["destination"])
            elif action == "delete":
                rename_exclusive(row["source"], row["backup"])
            else:
                chmod_owned(row["source"], row["before"], plan["mode"])
            result_path = row["destination"] if action in ("copy", "rename") else row["backup"] if action == "delete" else row["source"]
            after = snapshot(result_path)
            expected = row.get("staged", row["before"])
            if action == "chmod":
                expected = dict(expected, identity=expected["identity"][:5] + [plan["mode"]])
            if after["identity"][:2] != expected["identity"][:2] or not same_content(after, expected):
                raise ValueError("Published source changed during batch; retain journal for recovery")
            row["after"] = after
            row["phase"] = "done"
            save_plan(path, plan)
        plan["state"] = "applied"
        save_plan(path, plan)
    except BaseException:
        # Ignore cancellation while attempting restoration; failed restoration
        # retains the journal and never overwrites a newly occupied path.
        global cancelled
        cancelled = False
        try:
            undo(path, recovery=True)
        except Exception:
            plan = load_plan(path)
            plan["state"] = "needs-recovery"
            save_plan(path, plan)
        raise
    return load_plan(path)


def undo(path, recovery=False):
    path = Path(path)
    plan = load_plan(path)
    if plan["state"] != "applied" and not recovery:
        raise ValueError("No applied file batch to undo")
    action = plan["action"]
    rows = []
    for row in plan["rows"]:
        if row["phase"] in ("reviewed", "undone"):
            continue
        result_path = row["destination"] if action in ("copy", "rename") else row["backup"] if action == "delete" else row["source"]
        expected = row.get("after", row.get("staged", row["before"]))
        if row["phase"] == "undo-intent" and action != "chmod" and not exists(result_path):
            restored = row["backup"] if action == "copy" else row["source"]
            if not owned_state(restored, expected):
                raise ValueError("Interrupted restoration target changed")
            row["phase"] = "undone"
            save_plan(path, plan)
            continue
        if row["phase"] == "intent" and action != "chmod" and not exists(result_path):
            original = row["stage"] if action == "copy" else row["source"]
            if not owned_state(original, expected):
                raise ValueError("Interrupted publication source changed")
            continue
        if action == "chmod" and row["phase"] in ("intent", "undo-intent"):
            old = row["before"]
            changed = dict(old, identity=old["identity"][:5] + [plan["mode"]])
            if owned_state(result_path, old):
                row["phase"] = "undone"
                save_plan(path, plan)
                continue
            expected = changed
        if not owned_state(result_path, expected):
            raise ValueError(f"Applied target changed; recovery refuses overwrite: {result_path}")
        if action in ("rename", "delete") and exists(row["source"]):
            raise ValueError(f"Original source name is occupied: {row['source']}")
        if action == "copy" and exists(row["backup"]):
            raise ValueError("Copy undo retention path already exists")
        rows.append(row)
    for row in reversed(rows):
        row["phase"] = "undo-intent"
        save_plan(path, plan)
        if action == "copy":
            rename_exclusive(row["destination"], row["backup"])
        elif action == "rename":
            rename_exclusive(row["destination"], row["source"])
        elif action == "delete":
            rename_exclusive(row["backup"], row["source"])
        else:
            chmod_owned(row["source"], row.get("after", row["before"]), row["before"]["identity"][5])
        row["phase"] = "undone"
        save_plan(path, plan)
    plan["state"] = "rolled-back" if recovery else "undone"
    save_plan(path, plan)
    return plan


def summary(path, plan):
    return dict(plan=str(path), state=plan["state"], action=plan["action"], mode=plan.get("mode"),
                rows=[dict(source=row["source"], destination=row["destination"], kind=row["before"]["kind"], phase=row["phase"]) for row in plan["rows"]])


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, cancel)
    signal.signal(signal.SIGINT, cancel)
    request = json.loads(Path(sys.argv[1]).read_text())
    path = None
    try:
        if request["operation"] == "preview":
            path, plan = prepare(request, Path(sys.argv[2]).parent)
        else:
            path = Path(request["plan"])
            if request["operation"] == "inspect":
                plan = load_plan(path)
            elif request["operation"] == "apply":
                plan = apply(path)
            elif request["operation"] in ("undo", "recover"):
                plan = undo(path, recovery=request["operation"] == "recover")
            else:
                raise ValueError("Unsupported file-operation request")
        result = summary(path, plan)
    except Exception as error:
        result = dict(error=str(error))
        if path is not None and path.exists():
            result.update(summary(path, load_plan(path)))
    publish(Path(sys.argv[2]), scheme(result))
