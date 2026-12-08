"""Bounded regexp worker supporting an explicit familiar regexp subset.

Editor policy, query decisions and edits remain in Chez; this process only finds
matches and expands literal/backreference replacements over a source snapshot.
"""
import json
from pathlib import Path
import re
import signal
import sys
from lsp_transport import publish, scheme


CLASSES = {"[:digit:]": "0-9", "[:lower:]": "a-z", "[:upper:]": "A-Z", "[:alpha:]": "A-Za-z",
           "[:alnum:]": "A-Za-z0-9", "[:blank:]": " \\t", "[:space:]": "\\s", "[:word:]": "\\w",
           "[:xdigit:]": "A-Fa-f0-9"}


def translate(pattern, word_extra="_"):
    word = r"[\w" + re.escape(word_extra) + "]"
    start, end = f"(?<!{word})(?={word})", f"(?<={word})(?!{word})"
    out, i = [], 0
    while i < len(pattern):
        c = pattern[i]
        if c == "[":
            j = i + 1
            if j < len(pattern) and pattern[j] == "^":
                j += 1
            if j < len(pattern) and pattern[j] == "]":
                j += 1
            while j < len(pattern):
                if pattern.startswith("[:", j):
                    closing = pattern.find(":]", j + 2)
                    if closing < 0:
                        raise ValueError("Unterminated character class")
                    j = closing + 2
                    continue
                if pattern[j] == "]":
                    break
                j += 1
            if j >= len(pattern):
                raise ValueError("Unterminated bracket expression")
            part = pattern[i:j + 1].replace("\\", "\\\\")
            for name, value in CLASSES.items():
                part = part.replace(name, value)
            if "[:" in part:
                raise ValueError("Unsupported POSIX character class")
            out.append(part)
            i = j + 1
            continue
        if c != "\\":
            out.append("\\" + c if c in "()|{}" else c)
            i += 1
            continue
        i += 1
        if i >= len(pattern):
            raise ValueError("Trailing regexp backslash")
        c = pattern[i]
        if c in "()|{}":
            if c == "(" and i + 1 < len(pattern) and pattern[i + 1] == "?" and not pattern.startswith("?:", i + 1):
                raise ValueError("Only ordinary and noncapturing groups are supported")
            out.append(c)
        elif c in "wW":
            out.append(word if c == "w" else "[^" + word[1:])
        elif c == "<":
            out.append(start)
        elif c == ">":
            out.append(end)
        elif c in "bB":
            boundary = f"(?:{start}|{end})"
            out.append(boundary if c == "b" else f"(?!{boundary})")
        elif c in "`'":
            out.append(r"\A" if c == "`" else r"\Z")
        elif c == "_" and i + 1 < len(pattern) and pattern[i + 1] in "<>":
            i += 1
            out.append(start if pattern[i] == "<" else end)
        elif c.isdigit() and c != "0":
            out.append("\\" + c)
        elif c in "sScC=":
            raise ValueError("Syntax/category-table and point assertions are not supported yet")
        else:
            out.append(re.escape(c))
        i += 1
    return "".join(out)


def expand(replacement, match):
    out, i = [], 0
    while i < len(replacement):
        if replacement[i] != "\\":
            out.append(replacement[i])
        else:
            i += 1
            if i == len(replacement):
                raise ValueError("Trailing replacement backslash")
            c = replacement[i]
            if c == "&":
                out.append(match.group(0))
            elif c.isdigit() and c != "0":
                out.append(match.group(int(c)) or "")
            elif c == "\\":
                out.append("\\")
            else:
                raise ValueError("Replacement supports only \\&, \\1..\\9 and \\\\")
        i += 1
    return "".join(out)


def matches(request):
    text, low, high, start = request["text"], request["low"], request["high"], request["start"]
    if not 0 <= low <= start <= high <= len(text):
        raise ValueError("Invalid source bounds")
    expression = re.compile(translate(request["pattern"], request.get("wordExtra", "_")), re.MULTILINE)
    result = []
    for match in expression.finditer(text[low:high], start - low):
        if low + match.end() > request.get("stop", high):
            break
        result.append({"start": low + match.start(), "end": low + match.end(),
                       "replacement": expand(request.get("replacement", ""), match)})
        if len(result) > 10000:
            raise ValueError("Regexp match limit exceeded (10000)")
    return {"matches": result}


def timeout(_signal, _frame):
    raise TimeoutError("Regexp exceeded its two-second worker budget")


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    signal.setitimer(signal.ITIMER_REAL, 2)
    try:
        path = Path(sys.argv[1])
        if path.stat().st_size > 16 * 1024 * 1024:
            raise ValueError("Regexp source exceeds worker limit")
        result = matches(json.loads(path.read_text()))
    except Exception as error:
        result = {"error": str(error)}
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
    publish(Path(sys.argv[2]), scheme(result))
