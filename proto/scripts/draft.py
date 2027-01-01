import json, os, re, difflib
os.umask(0o077); os.makedirs("draft", exist_ok=True); t0 = float(open("out/clip.start").read())
W = json.load(open("out/clip.e2e-rnnt.fp32.json")); S = [(a - t0, b - t0, k) for a, b, k in json.load(open("out/long.spk.excl.json")) if b > t0 and a < t0 + 602]
def who(t): return min(S, key=lambda s: 0 if s[0] <= t <= s[1] else min(abs(s[0] - t), abs(s[1] - t)))[2]
turns = []
for w in W:
    k = who((w["s"] + w["e"]) / 2)
    if not turns or turns[-1][0] != k: turns.append([k, w["s"], []])
    turns[-1][2].append(w)
ids = {}
for k, _, _ in turns: ids.setdefault(k, f"Спикер {len(ids) + 1}")
f = lambda s: f"{int(s // 60):02d}:{int(s % 60):02d}"
out = []
for k, s, ws in turns:
    # long turns are split at sentence ends so that they are easier to correct
    cur, st = [], s
    for w in ws:
        if not cur: st = w["s"]
        cur.append(w["w"])
        if len(cur) >= 35 and w["w"][-1:] in ".?!": out.append(f"[{f(st)}] {ids[k]}: {' '.join(cur)}"); cur = []
    if cur: out.append(f"[{f(st)}] {ids[k]}: {' '.join(cur)}")
if os.path.exists("draft/черновик-10-минут.txt"): raise SystemExit("draft exists; not overwriting")
open("draft/черновик-10-минут.txt", "w").write("\n\n".join(out) + "\n")
print(len(out), "lines", ids, "single-word turns", sum(len(t[2]) == 1 for t in turns)); print("\n".join(out[:14])); print("LATIN:", re.findall(r"\S*[A-Za-z]\S*", " ".join(w["w"] for w in W)))
n = lambda p: [re.sub(r"[^\w]", "", w["w"].lower()) for w in json.load(open(p))]
a = n("out/clip.e2e-rnnt.fp32.json")
for p in ("rnnt.fp32", "e2e-rnnt.int8"):
    b = n(f"out/clip.{p}.json"); d = [(" ".join(a[i:j]), " ".join(b[k:l])) for t, i, j, k, l in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes() if t != "equal"]; print(p, len(d), d[:45])
