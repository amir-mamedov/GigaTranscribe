"""Run the scorer on synthetic transcripts without the benchmark recording."""
import json, shutil, subprocess, sys, tempfile, unittest
from pathlib import Path


class SpeakerScoring(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        for name in ("score.py", "score_tool.py"):
            shutil.copyfile(Path(__file__).with_name(name), scripts / name)
        draft = self.root / "draft"
        draft.mkdir()
        (draft / "черновик-10-минут.txt").write_text(
            "[00:00] Спикер 1: один\n[00:01] Спикер 2: два\n", encoding="utf-8")

    def score(self, labels):
        words = [dict(w=w, s=i, sp=sp) for i, (w, sp) in enumerate(zip(["один", "два"], labels))]
        words.append(dict(w="три", s=650, sp=0, overlap=True))
        path = self.root / "result.json"
        path.write_text(json.dumps(dict(words=words, speakers={"0": "Unknown", "1": "A", "2": "B"})))
        return subprocess.check_output([sys.executable, "-I", "-B", str(self.root / "scripts/score_tool.py"),
                                        str(path)], text=True)

    def test_unknown_is_an_error(self):
        report = self.score([0, 1])
        self.assertIn("wrong speaker 1/2 = 50.0%", report)
        self.assertIn("speakers 1, unknown 1, overlap words 0", report)

    def test_missing_voices(self):
        self.assertIn("wrong speaker 2/2 = 100.0%", self.score([0, 0]))
        self.assertIn("wrong speaker 0/0 = n/a", self.score([]))

    def test_permutation(self):
        self.assertIn("wrong speaker 0/2 = 0.0%", self.score([2, 1]))


if __name__ == "__main__":
    unittest.main()
