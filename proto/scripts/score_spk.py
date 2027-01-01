"""score_spk.py : word-level speaker errors against the corrected draft + paired bootstrap for ASR variants. Numbers only."""
import json, os, random, itertools, sys
sys.path.insert(0, "scripts")
from collections import Counter
from score import parse, norm, align, hyp, REF
T, _ = parse(REF); ref = [(t, k) for s, k, x in T for t in norm(x)]; R = [t for t, _ in ref]
H = hyp("out/clip.e2e-rnnt.fp32.json"); al = align(R, [h[0] for h in H])
W = [(ref[i][1], (H[j][1] + H[j][2]) / 2, i) for i, j in al if i is not None and j is not None]
def rttm(p): return [(float(f[3]), float(f[3]) + float(f[4]), f[7]) for f in (l.split() for l in open(p))]
def who(S, t):
    return min(S, key=lambda s: (max(s[0] - t, t - s[1], 0), s[1] - s[0]))[2]
t0 = float(open("out/clip.start").read())
sys_ = {"speakrs long (draft source)": [(a - t0, b - t0, k) for a, b, k in json.load(open("out/long.spk.excl.json")) if b > t0 and a < t0 + 602]}
for n, p in (("speakrs LONG keep=0.1", "out/clip.fromlong.k1.json"), ("speakrs clip auto", "out/clip.spk.excl.json"), ("sherpa clip N=2", "out/clip.sh2.rttm"), ("sherpa clip auto", "out/clip.shA.rttm")):
    if os.path.exists(p): sys_[n] = json.load(open(p)) if p.endswith("json") else rttm(p)
print("ref speaker changes", sum(a[0] != b[0] for a, b in zip(W, W[1:])), "aligned words", len(W))
bad = {}
for n, S in sys_.items():
    lab = [who(S, t) for _, t, _ in W]; hs = sorted(set(lab)); rs = sorted({k for k, _, _ in W}); C = Counter(zip((k for k, _, _ in W), lab))
    pad = hs + [None] * len(rs); best = max(itertools.permutations(pad, len(rs)), key=lambda p: sum(C[r, h] for r, h in zip(rs, p))); M = dict(zip(rs, best))
    err = [M[k] != l for (k, _, _), l in zip(W, lab)]; bad[n] = err
    print(f"{n}: speakers found {len({s[2] for s in S})}, speaker-word errors {sum(err)}/{len(W)} = {100 * sum(err) / len(W):.1f}%", "confusion", {f"{a}->{b}": c for (a, b), c in sorted(C.items())}, "errors/min", [sum(e for e, w in zip(err, W) if int(w[1] // 60) == m) for m in range(10)])
# paired bootstrap: per-reference-word error counts (insertions charged to the previous reference word), 20-word blocks
def per(name):
    h = hyp(f"out/clip.{name}.json"); e = [0] * len(R); last = 0
    for i, j in align(R, [x[0] for x in h]):
        if i is not None: last = i; e[i] += j is None or R[i] != h[j][0]
        else: e[last] += 1
    return e
base = per("e2e-rnnt.fp32"); random.seed(1)
for name in ("e2e-rnnt.int8", "rnnt.fp32"):
    o = per(name); bl = [sum(o[k:k + 20]) - sum(base[k:k + 20]) for k in range(0, len(R), 20)]
    d = sorted(100 * sum(random.choices(bl, k=len(bl))) / len(R) for _ in range(5000))
    print(f"{name} minus e2e fp32: {100 * sum(bl) / len(R):+.1f} pp WER, 95% [{d[125]:+.1f}, {d[4875]:+.1f}]")
