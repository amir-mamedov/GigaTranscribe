"""term_gap.py : for each missed Latin term, what the model wrote in its place. Isolated tokens and counts only."""
import re, sys, difflib
sys.path.insert(0, "scripts"); sys.dont_write_bytecode = True
from collections import Counter
from score import parse, norm, align, hyp, REF
T, _ = parse(REF); R = [t for _, _, x in T for t in norm(x)]
tr = dict(zip("абвгдезийклмнопрстуфхцчшщъыьэюя", "a b v g d e z i i k l m n o p r s t u f h c ch sh sh - y - e u ya".split())); tr["ж"] = "zh"
key = lambda s: re.sub(r"(.)\1", r"\1", "".join(tr.get(c, c) for c in s).replace("-", "").replace("y", "i").replace("w", "v").replace("ck", "k").replace("c", "k").replace("q", "k"))
for n in ("e2e-rnnt.fp32", "e2e-rnnt.int8"):
    H = [h[0] for h in hyp(f"out/clip.{n}.json")]; al = align(R, H); out = []; pos = 0
    for a, (i, j) in enumerate(al):
        if j is not None: pos = j
        if i is None or not re.search("[a-z]", R[i]) or (j is not None and R[i] == H[j]): continue
        best = (0, "-")
        for s in range(max(0, pos - 2), min(len(H), pos + 3)):
            for l in (1, 2, 3):
                w = H[s:s + l]; r = difflib.SequenceMatcher(None, key(R[i]), key("".join(w))).ratio()
                if len(w) == l and r > best[0]: best = (r, " ".join(w))
        kind = "a join/spacing" if best[1].replace(" ", "") == R[i] else "b similar >=.7" if best[0] >= .7 else "c not similar"
        out.append((kind, R[i], best[1] if best[0] >= .55 else "<other>", round(best[0], 2)))
    print(n, Counter(o[0] for o in out)); [print("  ", *o) for o in sorted(out)]
raw = " ".join(x for _, _, x in T)
print("reference Latin/mixed tokens as written:", Counter(re.sub(r"^\W+|\W+$", "", t) for t in raw.split() if re.search("[A-Za-z]", t)).most_common())
