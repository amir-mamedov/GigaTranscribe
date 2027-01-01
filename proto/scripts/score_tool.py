"""score_tool.py RESULT.json [OFFSET] : finished tool vs the corrected clip. Numbers only. The leftover 'Спикер 3' word is not scored for speaker."""
import json, os, re, sys, itertools
from collections import Counter
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.path.insert(0, "scripts"); sys.dont_write_bytecode = True
from score import parse, norm, align, REF
def main(path, t0):
    d = json.load(open(path)); T, _ = parse(REF); ref = [(t, k) for _, k, x in T for t in norm(x)]; R = [t for t, _ in ref]
    words = [w for w in d["words"] if t0 - .2 <= w["s"] <= t0 + 599.9]
    H = [(t, w["sp"]) for w in words for t in norm(w["w"])]
    al = align(R, [h[0] for h in H]); err = sum(i is None or j is None or R[i] != H[j][0] for i, j in al)
    lat = [(i, j) for i, j in al if i is not None and re.search("[a-z]", R[i])]; ok = sum(j is not None and R[i] == H[j][0] for i, j in lat)
    P = [(ref[i][1], H[j][1]) for i, j in al if i is not None and j is not None and ref[i][1] != "Спикер 3"]; C = Counter(P)
    # Unknown words count as errors. Allow either reference voice to be missing.
    candidates = sorted({h for _, h in P if h != 0}) + [None, None]
    best = max(sum(C[r, h] for r, h in zip(("Спикер 1", "Спикер 2"), p)) for p in itertools.permutations(candidates, 2))
    rate = f"{100 * (len(P) - best) / len(P):.1f}%" if P else "n/a"
    speakers = {w["sp"] for w in words if w["sp"] != 0}
    print(f"WER {100 * err / len(R):.1f}% ({err}/{len(R)}), terms {ok}/{len(lat)}, wrong speaker {len(P) - best}/{len(P)} = {rate}, speakers {len(speakers)}, unknown {sum(w['sp'] == 0 for w in words)}, overlap words {sum('overlap' in w for w in words)}")
main(os.path.abspath(sys.argv[1]) if os.path.isabs(sys.argv[1]) else os.path.join(os.path.dirname(os.getcwd()), "tool", sys.argv[1]), float(sys.argv[2]) if len(sys.argv) > 2 else 0)
