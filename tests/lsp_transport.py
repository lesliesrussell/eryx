"""Framing and data serialization regressions, independent of a live server."""
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("transport", Path(__file__).resolve().parent.parent / "scripts/lsp_transport.py")
transport = importlib.util.module_from_spec(spec)
spec.loader.exec_module(transport)


def frame(value):
    body = json.dumps(value, ensure_ascii=False).encode()
    return f"Content-Length: {len(body)}\r\n\r\n".encode() + body


class Framing(unittest.TestCase):
    def test_fragmented_and_coalesced_unicode(self):
        messages = [{"jsonrpc": "2.0", "id": 1, "result": "😀λ"}, {"jsonrpc": "2.0", "id": 2, "result": None}]
        data = b"".join(map(frame, messages))
        for size in (1, 3, 13, 65536):
            parser, results = transport.Frames(), []
            for index in range(0, len(data), size):
                results.extend(parser.feed(data[index:index + size]))
            self.assertEqual(results, messages)

    def test_invalid_headers_and_body(self):
        for data in (b"Content-Length: -1\r\n\r\n", b"Content-Length: 999999999\r\n\r\n",
                     b"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
                     b"Content-Length: 2\r\nContent-Type: text/plain; charset=utf-16\r\n\r\n{}",
                     b"Content-Length: 2\r\n\r\n{}", b"x" * 8193):
            with self.subTest(data=data[:80]), self.assertRaises(ValueError):
                transport.Frames().feed(data)

    def test_scheme_diagnostic_compatibility_is_notification_only(self):
        diagnostic = {"method": "textDocument/publishDiagnostics", "params": {"diagnostics": []}}
        self.assertEqual(transport.Frames(scheme_diagnostics=True).feed(frame(diagnostic)),
                         [dict(diagnostic, jsonrpc="2.0")])
        with self.assertRaises(ValueError):
            transport.Frames().feed(frame(diagnostic))
        with self.assertRaises(ValueError):
            transport.Frames(scheme_diagnostics=True).feed(frame(dict(diagnostic, id=1)))

    def test_scheme_strings_remain_data(self):
        self.assertEqual(transport.scheme({'x': '\x00"\\\n'}), '(("x" . "\\x0;\\"\\\\\\xa;"))')
        self.assertEqual(transport.scheme([True, False, None]), "#(#t #f json-null)")


if __name__ == "__main__":
    unittest.main()
