"""Exercise the Windows/Mac verifier with synthetic MOV fixtures only."""
from pathlib import Path
import subprocess
import tempfile
import unittest

from verify_clip import compare, inspect


class VerifierTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.mov = Path(folder.name) / "fixture.mov"

    def fixture(self, audio):
        sound = ["-f", "lavfi", "-i", "sine=duration=1", "-c:a", "aac"] if audio else []
        subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "lavfi", "-i",
                        "color=size=96x64:rate=12:duration=1", *sound,
                        "-c:v", "libx264", str(self.mov)], check=True)

    def test_decode_and_compare(self):
        self.fixture(True)
        result = inspect(self.mov, require_audio=True)
        self.assertEqual(result["decoded_video_frames"], 12)
        self.assertEqual(result["audio_tracks"], 1)
        txt = self.mov.with_suffix(".txt")
        txt.write_text("fixture.mov\n96 × 64 encoded · avc1\nAudio tracks · 1\n"
                       "Delivered · 96 × 64 · 420v · 8-bit\n", encoding="utf-8")
        compare(txt, result)
        txt.write_text("different.mov", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "mismatch"):
            compare(txt, result)

    def test_silent(self):
        self.fixture(False)
        self.assertEqual(inspect(self.mov)["audio_tracks"], 0)
        with self.assertRaisesRegex(ValueError, "No audio"):
            inspect(self.mov, require_audio=True)

    def test_corrupt_and_empty(self):
        for data in (b"", b"invalid movie"):
            self.mov.write_bytes(data)
            with self.assertRaises(ValueError):
                inspect(self.mov)


if __name__ == "__main__":
    unittest.main(verbosity=2)
