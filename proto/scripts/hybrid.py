"""hybrid.py RIVAL [OUT] [GIGAAM] : GigaAM text; a word is replaced only where the rival, at the same place, has a hard (non-russified) term from terms.txt. Writes out/clip.hybrid.json. Numbers only."""
import json, os, re, sys
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.dont_write_bytecode = True; sys.path[:0] = ["scripts", "../tool"]; os.umask(0o077)
from score import norm, align
from ot.terms import Terms
D = Terms("../tool/terms.txt"); hard = {l.split("=")[0].strip().lower() for l in open("../tool/terms.txt", encoding="utf-8-sig") if "=" in l and l[0] not in "#*"}
load = lambda f: D.apply(json.load(open(f"out/clip.{f}.json")))[0]
key = lambda w: " ".join(norm(w["w"])); G, B = load(sys.argv[3] if len(sys.argv) > 3 else "e2e-rnnt.fp32"), load(sys.argv[1]); isT = lambda w: key(w).split(" ")[0] in hard
out, n, add = [], 0, 0
for i, j in align([key(w) for w in G], [key(w) for w in B]):
    g, b = (G[i] if i is not None else None), (B[j] if j is not None else None)
    if g and b and isT(b) and not isT(g): out.append(dict(g, w=b["w"])); n += 1
    elif g: out.append(g)
    elif isT(b): out.append(b); add += 1
json.dump(out, open(f"out/clip.{sys.argv[2] if len(sys.argv) > 2 else 'hybrid'}.json", "w"), ensure_ascii=False); print("hybrid: replaced", n, "added", add)
