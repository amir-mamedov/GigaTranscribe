"""compare.py : four recognisers on the corrected clip. Prints counts and isolated Latin terms only.
bias: the reference is an edited GigaAM draft, so places where the user left GigaAM's word but both rivals agree on another one are also scored without."""
import json, os, re, sys
from collections import Counter
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.dont_write_bytecode = True; sys.path[:0] = ["scripts", "../tool"]
from score import parse, norm, align, REF
from ot.terms import Terms
D = Terms("../tool/terms.txt"); T, _ = parse(REF); R = [t for _, _, x in T for t in norm(x)]
lat = lambda s: bool(s and re.search("[a-z]", s)); FILL = {"э", "ээ", "эээ", "эм", "мм", "м", "а", "ммм", "хм", "ааа", "аа"}
M = {"GigaAM fp32": "e2e-rnnt.fp32", "GigaAM int8": "e2e-rnnt.int8", "Ribbon 1 int8": "ribbon1.int8", "TinyASR": "tinyasr"}
M.update({a.split("=")[0]: a.split("=")[1] for a in sys.argv[1:]})
def slots(H):
    """per reference word: hypothesis word or None; plus insertions before each reference word"""
    s, ins, n = [None] * len(R), {}, 0
    for i, j in align(R, H):
        if i is None: ins.setdefault(n, []).append(H[j])
        else: s[i] = None if j is None else H[j]; n = i + 1
    return s, ins
raw, dic = {}, {}
for n, f in M.items():
    W = json.load(open(f"out/clip.{f}.json")); raw[n] = slots([t for w in W for t in norm(w["w"])]); dic[n] = slots([t for w in D.apply(W)[0] for t in norm(w["w"])])
nl = sum(map(lat, R)); print("ref words", len(R), "Latin terms", nl)
for title, S in (("RAW", raw), ("WITH DICTIONARY", dic)):
    print("\n" + title)
    for n, (s, ins) in S.items():
        sub = [(r, h) for r, h in zip(R, s) if h is not None and h != r]; de = [r for r, h in zip(R, s) if h is None]; I = [w for v in ins.values() for w in v]
        e = len(sub) + len(de) + len(I)
        print(f"{n:15} WER {100*e/len(R):4.1f}% ({e}: sub {len(sub)} del {len(de)} ins {len(I)}) terms {sum(r == h for r, h in zip(R, s) if lat(r))}/{nl} | in errors: wrote Latin for Cyrillic {sum(lat(h) and not lat(r) for r, h in sub)}, digits {sum(any(c.isdigit() for c in r + h) for r, h in sub)}, fillers {sum(w in FILL for w in de + I)}")
G, A, B = (raw[k] for k in ("GigaAM fp32", "Ribbon 1 int8", "TinyASR"))
same = {i for i, r in enumerate(R) if G[0][i] == r and A[0][i] == B[0][i] != r}
subs = {i for i in same if A[0][i] is not None}; fixed = [i for i, r in enumerate(R) if G[0][i] != r]
print(f"\nBIAS: rivals agree against kept GigaAM word: {len(subs)} same other word, {len(same) - len(subs)} both missing; both insert same {sum(A[1].get(k) == v and G[1].get(k) != v for k, v in B[1].items())}")
for lab, ex in (("without same-other", subs), ("without both kinds", same)):
    print(lab, {n: f"{100*(sum(h != r for i, (r, h) in enumerate(zip(R, s)) if i not in ex) + sum(map(len, ins.values())))/(len(R)-len(ex)):.1f}%" for n, (s, ins) in raw.items()})
print("words the user corrected in GigaAM's draft:", len(fixed), "of them Latin", sum(lat(R[i]) for i in fixed), "| right:", {n: f"{sum(s[i] == R[i] for i in fixed)} (Latin {sum(s[i] == R[i] and lat(R[i]) for i in fixed)})" for n, (s, _) in raw.items()})
P = Counter(r for r in R if lat(r)); print("\nper term, raw:")
for t, c in P.most_common(): print(f"  {t} x{c}:", {n: sum(r == t == h for r, h in zip(R, s)) for n, (s, _) in raw.items()})
for n in list(M)[2:]: print(n, "Latin errors raw:", Counter((r, h) for r, h in zip(R, raw[n][0]) if lat(r) and h != r).most_common(40)); print("   Latin instead of Cyrillic:", Counter((r, h) for r, h in zip(R, raw[n][0]) if lat(h) and not lat(r)).most_common(25))
