"""Score a locked evaluation split. Write only pooled metrics to stdout."""
import argparse
from collections import Counter
import hashlib
from importlib.metadata import version
import json
import math
from pathlib import Path
import wave

from rapidfuzz.distance import Levenshtein

from hybrid import PROTO, VOCAB, Terms, fusion
from paired import paired_interval
from score import norm

DER_COLLAR = 0.25
TCP_COLLAR = 5.0
MIN_SESSIONS = 5


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def freeze():
    return dict(vocabulary_sha256=digest(VOCAB), score_py_sha256=digest(PROTO / "scripts/score.py"))


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def select(manifest, split):
    if read(PROTO / "freeze.json") != freeze() or manifest["freeze"] != freeze():
        raise ValueError("Vocabulary or normalization differs from lock")
    ids, audio, groups, selected = set(), set(), {}, []
    for row in manifest["sessions"]:
        if row["split"] not in ("train", "dev", "test", "synthetic"):
            raise ValueError("Invalid split")
        if not row["id"] or row["id"] in ids or row["audio_sha256"] in audio:
            raise ValueError("Missing or repeated session ID or repeated audio")
        ids.add(row["id"])
        audio.add(row["audio_sha256"])
        if not row["group"] or groups.setdefault(row["group"], row["split"]) != row["split"]:
            raise ValueError("Missing group or group crosses splits")
        if row["split"] == split:
            if row["consent"] != "aggregate" or row["annotation"] != (
                    "scripted" if split == "synthetic" else "blind-reviewed"):
                raise ValueError("Need authorization for aggregates and a reviewed reference")
            selected.append(row)
    if not selected or len({bool(r.get("rival")) for r in selected}) != 1:
        raise ValueError("Empty split or incomplete paired predictions")
    return selected


def words(rows):
    return [t for w in rows for t in norm(w["w"])]


def term_spans(tokens, vocabulary):
    """Non-overlapping, longest canonical phrase at each position."""
    i = 0
    limit = max(map(len, vocabulary))
    while i < len(tokens):
        for size in range(min(limit, len(tokens) - i), 0, -1):
            if tuple(tokens[i:i + size]) in vocabulary:
                yield i, i + size
                i += size
                break
        else:
            i += 1


def text_counts(reference, hypothesis, vocabulary):
    positions = {}
    for op, i, end, j, _ in Levenshtein.opcodes(reference, hypothesis):
        if op == "equal":
            positions.update((k, j + k - i) for k in range(i, end))
    expected = list(term_spans(reference, vocabulary))
    predicted = set(term_spans(hypothesis, vocabulary))
    matched = 0
    for i, end in expected:
        if i in positions and all(positions.get(k) == positions[i] + k - i for k in range(i, end)):
            matched += (positions[i], positions[i] + end - i) in predicted
    return Counter(errors=Levenshtein.distance(reference, hypothesis), words=len(reference),
                   matched=matched, predicted=len(predicted), expected=len(expected))


def rates(c):
    hits, expected, predicted = c["matched"], c["expected"], c["predicted"]
    return dict(c, wer=c["errors"] / c["words"],
                precision=hits / predicted if predicted else None,
                recall=hits / expected if expected else None,
                f1=2 * hits / (expected + predicted) if expected + predicted else None)


def speaker_counts(ref, hyp, duration):
    from pyannote.core import Annotation, Segment, Timeline
    from pyannote.metrics.diarization import DiarizationErrorRate
    from meeteval.wer import cpwer, tcpwer

    def annotation(doc):
        result = Annotation()
        for idx, (start, end, speaker) in enumerate(doc["segments"]):
            if not 0 <= start < end or not math.isfinite(end):
                raise ValueError("Invalid speech segment")
            result[Segment(start, end), idx] = str(speaker)
        return result

    def transcript(doc):
        rows = []
        for word in doc["words"]:
            if not 0 <= word["s"] < word["e"] or not math.isfinite(word["e"]):
                raise ValueError("Invalid word timing")
            tokens = norm(word["w"])
            if tokens:
                rows.append(dict(session_id="call", start_time=float(word["s"]), end_time=float(word["e"]),
                                 speaker=str(word["sp"]), words=" ".join(tokens)))
        return rows

    metric = DiarizationErrorRate(collar=DER_COLLAR, skip_overlap=False)
    detail = metric(annotation(ref), annotation(hyp), uem=Timeline([Segment(0, duration)]), detailed=True)
    a, b = transcript(ref), transcript(hyp)
    n = len(words(ref["words"]))
    if not n or not detail["total"]:
        raise ValueError("No scorable reference speech")
    return Counter(speaker_s=detail["total"], missed_s=detail["missed detection"],
                   false_alarm_s=detail["false alarm"], confusion_s=detail["confusion"],
                   cp_errors=cpwer(a, b)["call"].errors if b else n,
                   tcp_errors=tcpwer(a, b, collar=TCP_COLLAR)["call"].errors if b else n,
                   unknown_words=sum(len(norm(w["w"])) for w in hyp["words"] if str(w["sp"]) == "0"))


def evaluate(path, split, seed=1, draws=5000):
    sessions = select(read(path), split)
    vocabulary = {tuple(norm(t)) for t in Terms(VOCAB).canon if norm(t)}
    base, hybrid, speakers = Counter(), Counter(), Counter()
    pairs = {}
    for row in sessions:
        audio = path.parent / row["audio"]
        if row["audio_sha256"] != digest(audio):
            raise ValueError("Audio changed after selection")
        with wave.open(str(audio)) as f:
            duration = f.getnframes() / f.getframerate()
        ref = read(path.parent / row["reference"])
        hyp = read(path.parent / row["baseline"])
        if abs(hyp["source"]["duration"] - duration) > 0.02 or hyp["source"]["name"] != audio.name:
            raise ValueError("Baseline source mismatch")
        if any(w["e"] > duration + 0.01 for w in ref["words"]):
            raise ValueError("Reference extends past recording")
        tokens = words(ref["words"])
        baseline = text_counts(tokens, words(hyp["words"]), vocabulary)
        base.update(baseline)
        speakers.update(speaker_counts(ref, hyp, duration))
        if row.get("rival"):
            candidate = fusion(hyp, read(path.parent / row["rival"]))
            scores = text_counts(tokens, words(candidate), vocabulary)
            hybrid.update(scores)
            e, n = pairs.get(row["group"], (0, 0))
            pairs[row["group"]] = e + scores["errors"] - baseline["errors"], n + len(tokens)
    config = dict(**freeze(), der_collar_s=DER_COLLAR, skip_overlap=False, tcp_collar_s=TCP_COLLAR,
                  versions={p: version(p) for p in ("meeteval", "pyannote.metrics", "rapidfuzz")})
    report = dict(split=split, sessions=len(sessions), config=config, baseline=rates(base),
                  diarization=dict(speakers, der=sum(speakers[k] for k in ("missed_s", "false_alarm_s", "confusion_s"))
                                   / speakers["speaker_s"], cpwer=speakers["cp_errors"] / base["words"],
                                   tcpwer=speakers["tcp_errors"] / base["words"]))
    if hybrid:
        report["hybrid"] = rates(hybrid)
        report["groups"] = len(pairs)
        report["paired_wer"] = (paired_interval(list(pairs.values()), seed=seed, draws=draws)
                                if split == "test" and len(pairs) >= MIN_SESSIONS else None)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--split", choices=["test", "synthetic"], default="test")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--draws", type=int, default=5000)
    args = parser.parse_args()
    print(json.dumps(evaluate(args.manifest, args.split, args.seed, args.draws), indent=2, allow_nan=False))
