"""Run: TREE/python/bin/python3.12 -I -B tests/test_ot.py   (synthetic data only)"""
import json, os, re, sys, tempfile, time, unittest, wave
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
os.environ["OT_LANG"] = "ru"
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from ot import cli, formats, media
from ot.diar import fit_threshold
from ot.merge import assign, turns
from ot.terms import Terms, heard

T = Terms(os.path.join(os.path.dirname(__file__), "..", "terms.txt"))


def W(text, step=.5):
    return [{"w": w, "s": i * step, "e": i * step + .3, "p": -.1} for i, w in enumerate(text.split())]


def fix(text):
    return " ".join(w["w"] for w in T.apply(W(text))[0])


class Dictionary(unittest.TestCase):
    def test_rules(self):
        for a, b in {
            "открой гугл, пожалуйста": "открой Google, пожалуйста",
            "работаем с шейр поинтом.": "работаем с SharePoint'ом.",
            "это Share Point?": "это SharePoint?",
            "вызов апиай через гейтвей": "вызов API через Gateway",
            "два апиая": "два API'я",
            "через апиай-гейтвей": "через API-Gateway",
            "ветки гитлаба": "ветки GitLab'а",
            "скинь эксельку": "скинь эксельку",        # russified words stay
            "за гейтвеем": "за гейтвеем",
            "таблица в эксель": "таблица в Excel",
            "новый шейр, поинт потом": "новый шейр, поинт потом",  # punctuation separates
            "API уже верно": "API уже верно",
            "ты просто гугли это": "ты просто гугли это",
            "задача в джире": "задача в Jira'е",
            "к эскуэлю": "к SQL'ю",
            "в клод коде": "в Claude Code'е",
            "наш комплаенс центр": "наш Compliance центр",
        }.items():
            self.assertEqual(fix(a), b)

    def test_ordinary_russian_untouched(self):
        s = "просто процесс идёт по плану и мы пока с ним работаем у доски а потом пойдём гулять"
        self.assertEqual(fix(s), s)

    def test_times_kept(self):
        w, log = T.apply(W("наш шейр поинт готов"))
        self.assertEqual((w[1]["s"], w[1]["e"], len(w), len(log)), (.5, 1.3, 3, 1))


    def test_term_does_not_join_speakers(self):
        w = [dict(x, sp=i) for i, x in enumerate(W("шейр поинт"))]
        self.assertEqual(len(T.apply(w)[0]), 2)

    def test_replacements_can_be_undone(self):
        text = "(шейр поинт, два апиая? в гугл."
        once = T.apply(W(text))[0]
        self.assertEqual(" ".join(w["w"] for w in once), "(SharePoint, два API'я? в Google.")
        self.assertEqual(" ".join(w["w"] for w in heard(once)), text)
        self.assertEqual([w["w"] for w in T.apply(heard(once))[0]], [w["w"] for w in once])

    def test_second_pass_changes_nothing(self):
        once = T.apply(W("два апиая в шейр поинте и гугл"))[0]
        self.assertEqual(T.apply(once), (once, []))


class TermBoundaries(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name).resolve()
        self.options = SimpleNamespace(doctor=False, rename=None, update_terms=False, length=False,
                                       file=str(self.folder / "call.json"), out=str(self.folder),
                                       speakers=2, allow_synced=False, formats=None)
        self.enterContext(patch.object(cli, "TERMS", str(Path(__file__).resolve().parents[1] / "terms.txt")))

    def test_speakers_assigned_before_replacing_terms(self):
        o = self.options
        src = self.folder / "call.wav"
        o.file = str(src)
        with wave.open(o.file, "wb") as w:
            w.setparams((1, 2, 16000, 0, "NONE", "NONE"))
            w.writeframes(bytes(32000))
        key = cli.plan(o)[3]
        work = self.folder / ".transcribe-work" / key
        work.mkdir(parents=True)
        (work / "audio.wav").write_bytes(src.read_bytes())
        segments = [[0, .4, "A"], [.4, 1, "B"]]
        diar = dict(found=2, keep=.1, exclusive=segments, segments=segments)
        (work / "diar-2.json").write_text(json.dumps(diar))
        (work / "asr.json").write_text(json.dumps(W("гит хаб")))
        with patch.dict(os.environ, OT_KEY=key):
            cli.transcribe(o, ["txt"])
        words = json.loads((work / "result/call.json").read_text())["words"]
        self.assertEqual([(w["w"], w["sp"]) for w in words], [("гит", 1), ("хаб", 2)])

    def test_restore_word_metadata(self):
        words = [dict(w, sp=1) for w in W("гит хаб")]
        words[1].update(overlap=True, p=-.4)
        merged, _ = T.apply(words)
        self.assertEqual(len(merged), 1)
        self.assertTrue(merged[0]["overlap"])
        self.assertEqual(heard(json.loads(json.dumps(merged))), words)
        legacy = dict(merged[0])
        del legacy["orig_words"]
        self.assertEqual([w["w"] for w in heard([legacy])], ["гит", "хаб"])

class File(unittest.TestCase):
    def load(self, text):
        import tempfile
        with tempfile.NamedTemporaryFile("w", suffix=".txt", encoding="utf-8") as f:
            f.write(text); f.flush()
            return Terms(f.name)

    def test_hash_in_term(self):
        self.assertEqual(self.load("# c\nC# = си шарп  # note\n").forms["си шарп"], "C#")

    def test_invisible_characters(self):
        t = self.load("\ufeffA = а\n\u200b\nB = дата  дог, ге\u0438\u0306твей\n")
        self.assertEqual((t.forms["дата дог"], t.forms["гейтвей"]), ("B", "B"))

    def test_typo_reported(self):
        with self.assertRaisesRegex(ValueError, "строка 2"):
            self.load("A = а\nоопс\n")


class Threshold(unittest.TestCase):
    def model(self, shares):
        calls = []
        def run(keep):
            calls.append(keep)
            return max(1, sum(s > keep for s in shares)), keep
        return run, calls

    def test_reaches_requested(self):
        for shares, want in (([.6, .3, .05], 2), ([.5, .45], 2), ([.93, .07], 2), ([.4, .3, .2, .02], 3), ([.4, .3, .25, .05], 4), ([.5, .2, .15, .15], 1)):
            run, calls = self.model(shares)
            if want == 1: continue
            self.assertEqual(fit_threshold(run, want)[0], want, (shares, want))
            self.assertLessEqual(len(calls), 6)

    def test_cannot_add_speakers(self):
        run, calls = self.model([.6, .4])
        self.assertEqual(fit_threshold(run, 5)[0], 2)
        self.assertEqual(len(calls), 1)

    def test_two_is_one_run(self):
        run, calls = self.model([.7, .3])
        fit_threshold(run, 2)
        self.assertEqual(calls, [.1])


def doc(text="Привет всем. Да, привет! # *важно*", ex=((0, 1, "B"), (1, 9, "A")), seg=None):
    w, order = assign(W(text), ex, seg or ex)
    return {"version": 1, "source": {"name": "т_е_с_т.mkv", "duration": 9}, "speakers": {str(i): f"Спикер {i}" for i in order.values()},
            "warnings": [], "segments": [[a, b, order[k]] for a, b, k in ex], "words": w}


class Output(unittest.TestCase):
    def test_speakers_by_first_appearance(self):
        self.assertEqual([t["speaker"] for t in turns(doc()["words"])], [1, 2])

    def test_unknown_far_from_speech(self):
        w, _ = assign([{"w": "a", "s": 50, "e": 50.2}], [(0, 1, "A")], [(0, 1, "A")])
        self.assertEqual(w[0]["sp"], 0)

    def test_no_segments(self):
        self.assertEqual(assign(W("a b"), [], [])[0][0]["sp"], 0)

    def test_rttm_keeps_distinct_voices(self):
        d = doc()
        d["speakers"] = {"1": "Ann Lee", "2": "Ann_Lee"}
        self.assertEqual(len({line.split()[7] for line in formats.rttm(d).splitlines()}), 2)
        _, order = assign([], [(0, 1, "A")], [(0, 1, "A"), (0, 1, "B")])
        self.assertEqual(order, {"A": 1, "B": 2})

    def test_overlap(self):
        d = doc("раз два", ((0, 5, "A"),), ((0, 5, "A"), (0, 5, "B")))
        for k in ("txt", "md", "srt"):
            self.assertIn("одновременно", formats.ALL[k](d))

    def test_language_belongs_to_the_result(self):
        d = doc("раз два", ((0, 5, "A"),), ((0, 5, "A"), (0, 5, "B")))
        old = {k: f(d) for k, f in formats.ALL.items()}
        self.assertIn("Длительность", old["md"])
        d["lang"] = "ru"
        self.assertEqual(old, {k: f(d) for k, f in formats.ALL.items()})
        d["lang"] = "en"
        self.assertIn("at the same time", formats.txt(d)); self.assertIn("Duration", formats.md(d))

    def test_no_word_lost(self):
        d = doc(" ".join(f"слово{i}" + ("." if i % 9 == 0 else "") for i in range(500)), ((0, 100, "A"), (100, 300, "B")))
        for k in ("txt", "md", "srt"):
            self.assertEqual(re.findall(r"слово(\d+)", formats.ALL[k](d)), [str(i) for i in range(500)], k)

    def test_srt_valid(self):
        d = doc(" ".join(["слово"] * 300), ((0, 200, "A"),))
        ts = re.findall(r"(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)", formats.srt(d))
        v = [int(a) * 3600 + int(b) * 60 + int(c) + int(e) / 1000 for t in ts for a, b, c, e in (t[:4], t[4:])]
        self.assertEqual(v, sorted(v)); self.assertTrue(all(b > a for a, b in zip(v[::2], v[1::2])))

    def test_markdown_escaped(self):
        self.assertIn(r"\# \*важно\*", formats.md(doc()))


class Revisions(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name).resolve()
        self.options = SimpleNamespace(doctor=False, rename=None, update_terms=False, length=False,
                                       file=str(self.folder / "call.json"), out=str(self.folder),
                                       speakers=2, allow_synced=False, formats=None)
        self.enterContext(patch.object(cli, "TERMS", str(Path(__file__).resolve().parents[1] / "terms.txt")))

    def test_unchanged_dictionary_still_applies_other_options(self):
        o = self.options
        cli.save(doc("привет"), o.out, "call", ["txt", "txt"])
        o.update_terms, o.formats = True, "md"
        cli.revise(o, ["md"])
        self.assertTrue((self.folder / "call.md").is_file())
        o.rename, o.formats = "1=Анна", None
        cli.revise(o, [])
        self.assertEqual(json.loads(Path(o.file).read_text())["speakers"]["1"], "Анна")
        self.assertIn("Анна", (self.folder / "call.txt").read_text())

    def test_revision_checks_the_result_folder(self):
        o = self.options
        cloud = self.folder / "Dropbox"
        cloud.mkdir()
        o.file = str(cloud / "call.json")
        Path(o.file).touch()
        o.update_terms = True
        with self.assertRaises(cli.Stop):
            cli.plan(o)
        o.allow_synced = True
        self.assertEqual(cli.plan(o)[0], "rename")

class Length(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory(); self.addCleanup(d.cleanup); self.dir = d.name
        self.wav = os.path.join(d.name, "a.wav")
        with wave.open(self.wav, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(bytes(16000 * 2 * 7))

    def test_read(self):
        self.assertAlmostEqual(media.length(self.wav), 7, places=1)

    def test_unknown(self):
        bad = os.path.join(self.dir, "b.mp4"); open(bad, "w").write("not a film")
        self.assertIsNone(media.length(bad))
        self.assertIsNone(media.length(os.path.join(self.dir, "c.txt")))

    def test_slow_file_given_up(self):
        real = media.FFPROBE; self.addCleanup(setattr, media, "FFPROBE", real)
        media.FFPROBE = os.path.join(self.dir, "slow"); open(media.FFPROBE, "w").write("#!/bin/sh\nexec sleep 60\n"); os.chmod(media.FFPROBE, 0o700)
        t0 = time.time(); self.assertIsNone(media.length(self.wav)); self.assertLess(time.time() - t0, 15)


if __name__ == "__main__":
    unittest.main()
