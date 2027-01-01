"""Exercise the board comparison CLI on independent, tiny RGBA fixtures."""
import csv
import io
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

PROGRAM = Path(sys.argv.pop(1)).resolve()


def image(path, rgba, width=1):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    path.write_bytes(b"\x89PNG\r\n\x1a\n" +
                     chunk(b"IHDR", struct.pack(">2I5B", width, 1, 8, 6, 0, 0, 0)) +
                     chunk(b"IDAT", zlib.compress(b"\0" + bytes(rgba) * width)) +
                     chunk(b"IEND", b""))


class BoardComparison(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.source = Path(tmp.name, "source")
        self.render = Path(tmp.name, "render")
        self.source.mkdir()
        self.render.mkdir()

    def compare(self, *args):
        result = subprocess.run([PROGRAM, self.source, self.render, *args],
                                capture_output=True, text=True)
        self.assertGreaterEqual(result.returncode, 0, "CLI crashed")
        rows = list(csv.DictReader(io.StringIO(result.stdout)))
        return result, rows

    def test_partial_batch(self):
        for name in ("missing", "size", "broken", "match"):
            image(self.source / (name + ".png"), [0, 0, 0, 255])
        for name in ("extra", "match"):
            image(self.render / (name + ".png"), [0, 0, 0, 255])
        image(self.render / "size.png", [0, 0, 0, 255], 2)
        (self.render / "broken.png").write_bytes(b"bad")
        result, rows = self.compare()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([r["status"] for r in rows],
                         ["unreadable", "extra", "ok", "missing", "size"])
        self.assertIn("compared=1", result.stderr)

    def test_metrics_and_limit(self):
        image(self.source / "a,b.png", [0, 0, 0, 255])
        image(self.render / "a,b.png", [0, 0, 0, 235])
        result, rows = self.compare("--max-mae", "5")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(rows[0]["objectID"], "a,b")
        self.assertEqual(float(rows[0]["MAE"]), 5)
        self.assertEqual(float(rows[0]["over8Percent"]), 100)
        result, rows = self.compare("--max-mae", "4.9")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(rows[0]["status"], "threshold")

    def test_blank_references_are_visible_and_still_counted(self):
        for folder in (self.source, self.render):
            image(folder / "empty.png", [200, 10, 9, 0])
        image(self.source / "ref.png", [0, 0, 0, 0])
        image(self.render / "ref.png", [255, 255, 255, 255])
        image(self.source / "actual.png", [0, 0, 0, 60])
        image(self.render / "actual.png", [0, 0, 0, 0])
        result, rows = self.compare()
        self.assertEqual(result.returncode, 0)
        self.assertEqual([row.get("blank") for row in rows], ["render", "both", "reference"])
        self.assertEqual(float(rows[-1]["MAE"]), 255)
        self.assertIn("pixels=3", result.stderr)
        self.assertIn("blankReferenceOnly=1", result.stderr)
        self.assertIn("blankRenderOnly=1", result.stderr)

    def test_empty_or_invalid_never_passes(self):
        self.assertNotEqual(self.compare()[0].returncode, 0)
        for folder in (self.source, self.render):
            image(folder / "same.png", [0, 0, 0, 255])
        self.assertNotEqual(self.compare("--max-mae", "nan")[0].returncode, 0)


if __name__ == "__main__":
    unittest.main()
