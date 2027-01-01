"""Synthetic runtime checks. Set TEST_FFMPEG_DIR for a packaged decoder."""
import json, os, re, shutil, subprocess, sys, tempfile, time, unittest, wave
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from ot import cli, formats, media


class Runtime(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name).resolve()
        self.audio = self.folder / "audio.wav"
        with wave.open(str(self.audio), "wb") as w:
            w.setparams((1, 2, 16000, 0, "NONE", "NONE"))
            w.writeframes(bytes(64000))

    def test_one_voice_needs_only_duration(self):
        with patch.object(media, "load", side_effect=AssertionError("loaded waveform")):
            cli.stage(["diar", str(self.folder), "1", "diar.json"])
        result = json.loads((self.folder / "diar.json").read_text())
        self.assertEqual(result["segments"], [[0, 2, "A"]])
        self.assertEqual(result["segments"], result["exclusive"])
        self.assertEqual(result["runs"], 0)

    def test_partial_decode(self):
        for exe in ("ffmpeg", "ffprobe"):
            path = shutil.which(exe, path=os.getenv("TEST_FFMPEG_DIR"))
            if not path:
                self.skipTest("missing " + exe)
            self.enterContext(patch.object(media, exe.upper(), path))
        target = self.folder / "clean.wav"
        media.to_wav(str(self.audio), str(target))
        self.assertEqual(media.duration(str(target)), 2)
        self.audio.write_bytes(self.audio.read_bytes()[:40000])
        dst = self.folder / "broken.wav"
        with self.assertRaises(media.MediaError):
            media.to_wav(str(self.audio), str(dst))
        self.assertFalse(dst.exists())

    def test_visible_stem(self):
        for name, expected in [(".meeting.wav", "meeting"), ("...call.wav", "call"), ("call.wav", "call")]:
            file = self.folder / name
            file.touch()
            opts = SimpleNamespace(doctor=False, rename=None, update_terms=False, length=False,
                                   allow_synced=False, file=str(file), out=str(self.folder))
            self.assertEqual(cli.plan(opts)[4], expected)

    def test_short_subtitles(self):
        words = [dict(w=text, s=t, e=t+.08, sp=i) for i, (text,t) in enumerate(
            [("first",0), ("second",.01), ("third",.01), ("last",.02)])]
        srt = formats.srt(dict(words=words, speakers={}))
        times = re.findall(r"\d\d:\d\d:\d\d,\d{3}", srt)
        self.assertEqual(len(times), 8)
        self.assertEqual(times, sorted(times))
        self.assertTrue(all(a < b for a,b in zip(times[::2],times[1::2])))
        for w in words:
            self.assertIn(w["w"], srt)

    @unittest.skipUnless(shutil.which("zsh"), "requires zsh")
    def test_cleanup_respects_live_locks(self):
        base = self.folder / ".transcribe-work"
        base.mkdir()
        keys = ["1"*16, "2"*16, "3"*16]
        old = time.time() - 9*86400
        for key in keys:
            for path in (base / key, base / (key+".lock")):
                path.touch() if path.suffix else path.mkdir()
                os.utime(path, (old, old))
        script = (ROOT / "bundle/launch.zsh").read_text()
        block = script[script.index("zmodload zsh/system"):script.index("[[ -L $work ]]")]
        setup = 'emulate -R zsh; setopt extended_glob no_unset; base=$1; key=$2; work=$base/$key; warn(){ :; }; '
        hold = 'zmodload zsh/system; zsystem flock -t 0 "$base/$key.lock" || exit 1; print ready; read -r line'
        with subprocess.Popen(["zsh", "-fc", setup+hold, "hold", str(base), keys[1]],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as proc:
            try:
                self.assertEqual(proc.stdout.readline().strip(), "ready")
                subprocess.run(["zsh", "-fc", setup+block, "run", str(base), keys[0]], check=True)
                for key in keys[:2]:
                    self.assertTrue((base/key).is_dir())
                    self.assertTrue((base/(key+".lock")).is_file())
                self.assertFalse((base/keys[2]).exists())
            finally:
                proc.communicate("done\n")


if __name__ == "__main__":
    unittest.main()
