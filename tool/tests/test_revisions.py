"""Simulate competing editors and interruption between output replacements."""
import contextlib, io, json, os, sys, tempfile, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ot import cli, formats


class Revisions(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name).resolve()
        self.enterContext(contextlib.redirect_stdout(io.StringIO()))
        self.enterContext(contextlib.redirect_stderr(io.StringIO()))
        self.create("other")
        self.create("call")

    def create(self, stem):
        doc = dict(version=1, source=dict(name=stem, duration=3), speakers={"1": "A", "2": "B"},
                   words=[dict(w="hello", sp=1, s=.2, e=.7)], warnings=[], segments=[[0, 3, 1]])
        cli.save(doc, str(self.folder), stem, list(formats.ALL))

    def edit(self, name, stem="call"):
        o = SimpleNamespace(doctor=False, rename=name, update_terms=False, file=str(self.folder / (stem + ".json")),
                            out=str(self.folder), formats=None, allow_synced=False)
        cli.revise(o, [])

    def test_conflict_is_per_transcript(self):
        save = cli.save
        def compete(*args):
            with patch.object(cli, "save", save):
                self.edit("1=Elsewhere", "other")
                with self.assertRaises(cli.Stop):
                    self.edit("2=Concurrent")
            save(*args)
        with patch.object(cli, "save", compete):
            self.edit("1=First")
        self.edit("2=Second")
        self.assertEqual(json.loads((self.folder / "call.json").read_text())["speakers"], {"1":"First","2":"Second"})

    def test_preserve_manual_edit_after_interruption(self):
        replace = os.replace
        def interrupt(src, dst):
            replace(src, dst)
            if str(dst).endswith(".json.pending"):
                raise KeyboardInterrupt
        with patch.object(os, "replace", interrupt), self.assertRaises(KeyboardInterrupt):
            self.edit("1=First")
        original = (self.folder / "call.md").read_bytes()
        output = self.folder / "call.txt"
        output.write_text("changed after interruption")
        with self.assertRaisesRegex(cli.Stop, "json.pending"):
            self.edit("2=Second")
        self.assertEqual((self.folder / "call.md").read_bytes(), original)
        self.assertTrue((self.folder / "call.md.part").exists())
        self.assertEqual(output.read_text(), "changed after interruption")
        self.assertTrue((self.folder / "call.json.pending").exists())

    def test_legacy_exports(self):
        path = self.folder / "call.json"
        doc = json.loads(path.read_text())
        doc["speakers"]["2"] = "A"
        doc["segments"] = [[0, 1, 1], [1, 3, 2]]
        doc["words"].append(dict(w="world", sp=2, s=.21, e=.8))
        path.write_text(json.dumps(doc))
        for kind, text in {
            "srt": "1\n00:00:00,200 --> 00:00:00,250\nA: hello\n\n2\n00:00:00,210 --> 00:00:00,910\nA: world\n",
            "rttm": "".join(f"SPEAKER audio 1 {i}.000 {i+1}.000 <NA> <NA> A <NA> <NA>\n" for i in range(2)),
        }.items():
            path.with_suffix("." + kind).write_text(text)
        self.edit("1=First")
        for kind in ("srt", "rttm"):
            self.assertFalse(list(self.folder.glob("call (*)." + kind)))
            path.with_suffix("." + kind).write_text("manual")
        self.edit("1=Next")
        for kind in ("srt", "rttm"):
            self.assertEqual([p.read_text() for p in self.folder.glob("call (*)." + kind)], ["manual"])

    def test_restart_after_each_replace(self):
        replace = os.replace
        for kind in (*formats.ALL, "json"):
            with self.subTest(kind=kind):
                stem = "test-" + kind
                self.create(stem)
                base = self.folder / stem
                base.with_suffix(".txt").write_text("hand edited")
                def interrupt(src, dst):
                    replace(src, dst)
                    if Path(dst) == base.with_suffix("." + kind):
                        raise KeyboardInterrupt
                with patch.object(os, "replace", interrupt), self.assertRaises(KeyboardInterrupt):
                    self.edit("1=First", stem)
                for _ in range(2):
                    self.edit("2=Second", stem)
                doc = json.loads(base.with_suffix(".json").read_text())
                self.assertEqual(doc["speakers"], {"1":"First","2":"Second"})
                for k, render in formats.ALL.items():
                    self.assertEqual(base.with_suffix("." + k).read_text(), render(doc))
                self.assertEqual([p.read_text() for p in self.folder.glob(stem + " (*).txt")], ["hand edited"])


if __name__ == "__main__":
    unittest.main()
