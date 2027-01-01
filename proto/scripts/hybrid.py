"""Fuse two recognizers offline. Keep the original CLI for the historical clip."""
import json
import os
from pathlib import Path
import sys

from score import norm

PROTO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROTO.parent / "tool"))
from ot.terms import Terms

VOCAB = PROTO.parent / "tool" / "terms.txt"


def merge(baseline, rival, dictionary=VOCAB):
    """Inputs have already been rewritten with the same dictionary."""
    from rapidfuzz.distance import Levenshtein

    lines = dictionary.read_text(encoding="utf-8-sig").splitlines()
    hard = {line.partition("=")[0].strip().lower() for line in lines
            if "=" in line and not line.lstrip().startswith(("#", "*"))}

    def key(word):
        return " ".join(norm(word["w"]))

    def is_term(word):
        return key(word).split(" ")[0] in hard

    ops = Levenshtein.opcodes(list(map(key, baseline)), list(map(key, rival)))
    out, replaced, added = [], 0, 0
    for op, i, end, j, stop in ops:
        if op == "replace":
            for g, b in zip(baseline[i:end], rival[j:stop], strict=True):
                if is_term(b) and not is_term(g):
                    out.append(dict(g, w=b["w"]))
                    replaced += 1
                else:
                    out.append(g)
        elif op == "insert":
            for b in rival[j:stop]:
                if is_term(b):
                    out.append(b)
                    added += 1
        else:
            out.extend(baseline[i:end])
    return out, replaced, added


def fusion(baseline, rival):
    if isinstance(rival, dict) and "transcription" in rival:
        rival = [dict(w=word, s=seg["offsets"]["from"] / 1000, e=seg["offsets"]["to"] / 1000)
                 for seg in rival["transcription"] for word in seg["text"].split()]
    adjusted = Terms(VOCAB).apply(rival)[0]
    return merge(baseline["words"], adjusted)[0]


def main():
    os.umask(0o077)
    if sys.argv[1:2] == ["--pair"]:
        baseline, rival = [json.loads(Path(arg).read_text()) for arg in sys.argv[2:4]]
        print("hybrid words", len(fusion(baseline, rival)))
        return
    dictionary = Terms(VOCAB)

    def load(name):
        return dictionary.apply(json.loads((PROTO / "out" / f"clip.{name}.json").read_text()))[0]

    base = sys.argv[3] if len(sys.argv) > 3 else "e2e-rnnt.fp32"
    result, replaced, added = merge(load(base), load(sys.argv[1]))
    name = sys.argv[2] if len(sys.argv) > 2 else "hybrid"
    (PROTO / "out" / f"clip.{name}.json").write_text(json.dumps(result, ensure_ascii=False))
    print("hybrid: replaced", replaced, "added", added)


if __name__ == "__main__":
    main()
