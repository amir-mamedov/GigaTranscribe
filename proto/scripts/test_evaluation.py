"""Small deterministic tests. No models or recordings required."""
import json
from pathlib import Path
import tempfile
import unittest
import wave

from benchmark import stages
from evaluate import digest, evaluate, freeze, rates, select, speaker_counts, text_counts
from hybrid import fusion
from paired import paired_interval


def session(**kwargs):
    row = dict(id="a", group="a", split="test", consent="aggregate", annotation="blind-reviewed", audio_sha256="a")
    row.update(kwargs)
    return row


def doc(text="API", start=0.1, speaker=1):
    return dict(words=[dict(w=text, s=start, e=start + 0.1, sp=speaker)], segments=[[0, 1, speaker]])


class Evaluation(unittest.TestCase):
    def test_uneven_blocks(self):
        # The WER difference is always 100 points even if the short block is repeated.
        result = paired_interval([(20, 20), (13, 13)], seed=17, draws=100)
        self.assertEqual(result["ci95_pp"], [100, 100])
        self.assertEqual(result["seed"], 17)
        self.assertEqual(result["draws"], 100)
        self.assertEqual(paired_interval([(1, 2), (-2, 3)])["delta_pp"], -20)

    def test_protect_split(self):
        def check(*rows):
            return select(dict(freeze=freeze(), sessions=rows), "test")
        self.assertEqual(check(session()), [session()])
        with self.assertRaises(ValueError):
            check(session(), session(id="b", audio_sha256="b", split="dev"))
        with self.assertRaises(ValueError):
            check(session(), session(id="b", group="b"))
        with self.assertRaises(ValueError):
            check(session(consent="pending"))
        with self.assertRaises(ValueError):
            check(session(annotation="scripted"))
        with self.assertRaises(ValueError):
            select(dict(freeze={}, sessions=[session()]), "test")
        with self.assertRaises(ValueError):
            check(session(), session(id="b", audio_sha256="b", rival="b.json"))

    def test_term_duplicates_and_insertions(self):
        c = rates(text_counts(["api", "ci", "cd"], ["api", "api", "ci", "no"], {("api",), ("ci", "cd")}))
        self.assertEqual((c["precision"], c["recall"], c["f1"]), (.5, .5, .5))
        self.assertEqual(c["errors"], 2)

    def test_fusion(self):
        alternative = {"transcription": [dict(text="докер", offsets={"from": 0, "to": 500})]}
        self.assertEqual(fusion(doc("слово"), alternative)[0]["w"], "Docker")
        self.assertEqual(fusion(doc("API"), alternative)[0]["w"], "API")

    def test_overlap_and_collar(self):
        ref = doc()
        ref["segments"].append([0, 1, 2])
        result = speaker_counts(ref, doc(speaker=5), 1)
        self.assertAlmostEqual(result["speaker_s"], 1.5)
        self.assertAlmostEqual(result["missed_s"], .75)

    def test_timing(self):
        result = speaker_counts(doc(), doc(start=9, speaker=2), 10)
        self.assertEqual(result["cp_errors"], 0)
        self.assertGreater(result["tcp_errors"], 0)

    def test_all_deleted(self):
        result = speaker_counts(doc(), dict(words=[], segments=[]), 1)
        self.assertEqual(result["cp_errors"], 1)
        self.assertEqual(result["tcp_errors"], 1)
        self.assertEqual(result["speaker_s"], result["missed_s"])

    def test_log_parsing(self):
        for log in ("Speakers 11 s, transcribing 3 s.", "Спикеры 11 с, распознавание 3 с."):
            self.assertEqual(stages(log), dict(decode_and_diarization_s=11, recognition_s=3))
        self.assertIsNone(stages("No stages"))

    def test_aggregate_and_resampling(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rows = []
            for i in range(5):
                audio = root / f"{i}.wav"
                with wave.open(str(audio), "wb") as out:
                    out.setparams((1, 2, 16000, 0, "NONE", "NONE"))
                    out.writeframes(bytes([i]) * 32000)
                (root / f"{i}.json").write_text(json.dumps(dict(doc(), source=dict(name=audio.name, duration=1))))
                rows.append(session(id=str(i), group=str(i), audio=audio.name, audio_sha256=digest(audio),
                                    baseline=f"{i}.json", reference="ref.json", rival="rival.json"))
            (root / "ref.json").write_text(json.dumps(doc()))
            (root / "rival.json").write_text("[]")
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps(dict(freeze=freeze(), sessions=rows)))
            report = evaluate(manifest, "test", seed=3, draws=100)
            self.assertEqual(report["paired_wer"]["units"], 5)
            self.assertEqual(report["diarization"]["der"], 0)
            self.assertNotIn("API", json.dumps(report))
            self.assertNotIn(".wav", json.dumps(report))
            audio.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                evaluate(manifest, "test")


if __name__ == "__main__":
    unittest.main()
