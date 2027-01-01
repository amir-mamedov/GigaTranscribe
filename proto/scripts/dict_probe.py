"""dict_probe.py : what kinds of ASR error remain. Isolated Latin terms and counts only."""
import re, sys
sys.path.insert(0, "scripts"); sys.dont_write_bytecode = True
from collections import Counter, defaultdict
from score import parse, norm, align, hyp, REF
T, _ = parse(REF); R = [t for _, _, x in T for t in norm(x)]
lat = lambda s: bool(re.search("[a-z]", s))
ref_terms = Counter(t for t in R if lat(t)); print("reference Latin terms:", dict(ref_terms))
for n in ("e2e-rnnt.fp32", "e2e-rnnt.int8"):
    H = [h[0] for h in hyp(f"out/clip.{n}.json")]; al = align(R, H); c = Counter(); L = defaultdict(lambda: [0, 0])
    for i, j in al:
        k = "del" if j is None else "ins" if i is None else "ok" if R[i] == H[j] else "sub"
        if i is not None and lat(R[i]): L[R[i]][0] += k == "ok"; L[R[i]][1] += 1; c["latin term " + ("ok" if k == "ok" else "wrong")] += 1
        elif j is not None and lat(H[j]) and k != "ok": c["model Latin, reference not"] += 1
        elif k != "ok": c["ordinary word " + k] += 1
    m = [(a, f"{v[0]}/{v[1]}") for a, v in L.items()]; print(n, dict(c)); print("   per term:", dict(m))
