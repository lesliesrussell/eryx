import importlib.util
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import text_regexp as regexp


class Regexps(unittest.TestCase):
    def find(self, pattern, text, replacement="", **kwargs):
        return regexp.matches(dict(pattern=pattern, text=text, replacement=replacement, low=0, high=len(text), start=0, **kwargs))["matches"]

    def test_groups_alternatives_and_backreferences(self):
        self.assertEqual([m["replacement"] for m in self.find(r"\(ab\|cd\)-\([0-9]+\)", "ab-12 cd-34", r"\2:\1")], ["12:ab", "34:cd"])
        self.assertEqual(len(self.find(r"\(x\)\1", "xx")), 1)

    def test_literal_parens_and_repetition(self):
        self.assertEqual(len(self.find("(x)", "(x) x")), 1)
        self.assertEqual(self.find(r"x\{2,3\}", "xxxx")[0]["end"], 3)

    def test_brackets_classes_and_word_boundaries(self):
        self.assertEqual(len(self.find("[[:digit:]]+", "a12 λ3")), 2)
        self.assertEqual(len(self.find(r"\<word\>", "word wordy sword")), 1)
        self.assertEqual(len(self.find(r"\(?:a\|b\)", "ab")), 2)

    def test_zero_width_and_unicode_offsets(self):
        self.assertEqual([m["start"] for m in self.find("^", "😀\nλ")], [0, 2])
        self.assertEqual(self.find("λ", "😀λ")[0]["start"], 1)
        self.assertEqual(self.find("x", "x", r"\&\\")[0]["replacement"], "x\\")

    def test_unsupported_and_invalid_constructs_refuse(self):
        for pattern in (r"\sw", r"\cw", r"\=", "[", "\\", r"\(?1:a\)"):
            with self.subTest(pattern=pattern), self.assertRaises((ValueError, re.error)):
                self.find(pattern, "text")


if __name__ == "__main__":
    unittest.main()
