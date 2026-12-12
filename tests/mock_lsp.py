"""Deterministic local LSP fixture; never used as a production language server."""
import json
import sys
import time

opened = {}
delayed = []


def send(message):
    body = json.dumps(dict(jsonrpc="2.0", **message), ensure_ascii=False).encode()
    frame = f"Content-Length: {len(body)}\r\n\r\n".encode() + body
    for offset in range(0, len(frame), 7):
        sys.stdout.buffer.write(frame[offset:offset + 7])
        sys.stdout.buffer.flush()


while True:
    headers = {}
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            sys.exit(0)
        if line == b"\r\n":
            break
        key, value = line.decode().split(":", 1)
        headers[key.lower()] = value.strip()
    message = json.loads(sys.stdin.buffer.read(int(headers["content-length"])))
    method, params = message.get("method"), message.get("params", {})
    request_id = message.get("id")
    if method == "initialize":
        send(dict(id=request_id, result={"capabilities": {"positionEncoding": "utf-16", "textDocumentSync": 1, "hoverProvider": True, "completionProvider": {}, "renameProvider": True, "documentFormattingProvider": True, "codeActionProvider": True, "documentSymbolProvider": True, "workspaceSymbolProvider": True, "foldingRangeProvider": True, "inlayHintProvider": True, "semanticTokensProvider": {"legend": {"tokenTypes": ["keyword"], "tokenModifiers": []}, "full": True}}}))
    elif method == "textDocument/didOpen":
        doc = params["textDocument"]
        opened[doc["uri"]] = dict(text=doc["text"], version=doc["version"])
    elif method == "textDocument/didChange":
        doc = params["textDocument"]
        opened[doc["uri"]] = dict(text=params["contentChanges"][0]["text"], version=doc["version"])
    elif method == "textDocument/didClose":
        opened.pop(params["textDocument"]["uri"], None)
    elif method == "textDocument/hover":
        send(dict(id=request_id, result={"contents": {"kind": "plaintext", "value": "HELLO λ"}}))
    elif method == "textDocument/completion":
        text = opened[params["textDocument"]["uri"]]["text"]
        if "empty-completion-list" in text:
            send(dict(id=request_id, result={"isIncomplete": False, "items": []}))
        elif "null-completions" in text:
            send(dict(id=request_id, result=None))
        else:
            send(dict(id=request_id, result=[{"label": "completed", "textEdit": {"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}}, "newText": "COMPLETED"}}]))
    elif method == "textDocument/rename":
        send(dict(id=request_id, result={"changes": {params["textDocument"]["uri"]: [{"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}, "newText": params["newName"]}]}}))
    elif method == "textDocument/formatting":
        send(dict(id=request_id, result=[{"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}}, "newText": "FORMATTED"}]))
    elif method == "textDocument/codeAction":
        send(dict(id=request_id, result=[{"title": "Add marker", "edit": {"changes": {params["textDocument"]["uri"]: [{"range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}}, "newText": "ACTION"}]}}}]))
    elif method == "textDocument/semanticTokens/full":
        send(dict(id=request_id, result={"data": [0, 0, 1, 0, 0]}))
    elif method == "textDocument/inlayHint":
        send(dict(id=request_id, result=[{"position": {"line": 0, "character": 0}, "label": "HINT", "paddingRight": True}]))
    elif method == "textDocument/foldingRange":
        send(dict(id=request_id, result=[{"startLine": 0, "endLine": 1}]))
    elif method == "textDocument/documentSymbol":
        send(dict(id=request_id, result=[{"name": "probe", "kind": 12, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}, "selectionRange": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}}]))
    elif method == "workspace/symbol":
        send(dict(id=request_id, result=[{"name": "probe", "kind": 12, "location": {"uri": next(iter(opened)), "range": {"start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 1}}}}]))
    elif method == "test/document":
        send(dict(id=request_id, result=opened.get(params["uri"])))
    elif method == "test/delay":
        delayed.append((request_id, params))
    elif method == "test/flush":
        for delayed_id, result in reversed(delayed):
            send(dict(id=delayed_id, result=result))
        delayed.clear()
        send(dict(id=request_id, result=True))
    elif method == "test/exit":
        sys.exit(3)
    elif request_id is not None:
        send(dict(id=request_id, result=params))
