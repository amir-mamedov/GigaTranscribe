"""score.py : scores ASR outputs against the corrected draft. Prints numbers and isolated terms only, never running text."""
import json, re, sys
from collections import Counter
REF = "draft/черновик-10-минут.txt"
def norm(s): return [t for t in re.sub(r"[^\w\s]", " ", s.lower().replace("ё", "е")).replace("_", " ").split()]
def parse(path):
    turns, other = [], 0
    for l in open(path, encoding="utf-8").read().splitlines():
        if not l.strip(): continue
        m = re.match(r"\s*\[(\d+):(\d+)\]\s*(Спикер\s*\d+)\s*:?\s*(.*)", l)
        if m: turns.append([int(m[1]) * 60 + int(m[2]), re.sub(r"\s+", " ", m[3]), m[4]])
        else:
            other += 1
            if turns: turns[-1][2] += " " + l
    return turns, other
def align(r, h):
    n, m = len(r), len(h); D = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n + 1): D[i][0] = i
    for j in range(m + 1): D[0][j] = j
    for i in range(1, n + 1):
        for j in range(1, m + 1): D[i][j] = min(D[i-1][j-1] + (r[i-1] != h[j-1]), D[i-1][j] + 1, D[i][j-1] + 1)
    i, j, o = n, m, []
    while i or j:
        if i and j and D[i][j] == D[i-1][j-1] + (r[i-1] != h[j-1]): i -= 1; j -= 1; o.append((i, j))
        elif i and D[i][j] == D[i-1][j] + 1: i -= 1; o.append((i, None))
        else: j -= 1; o.append((None, j))
    return o[::-1]
def hyp(p):
    out = []
    for w in json.load(open(p)):
        for t in norm(w["w"]): out.append((t, w["s"], w["e"]))
    return out
def counts(r, h):
    c = Counter()
    for i, j in align(r, h): c["del" if j is None else "ins" if i is None else "ok" if r[i] == h[j] else "sub"] += 1
    return c
if __name__ == "__main__":
    T, other = parse(REF); ref = [(t, k, s) for s, k, x in T for t in norm(x)]; R = [t for t, _, _ in ref]
    print("turns", len(T), "untimed lines", other, "monotonic", all(a[0] <= b[0] for a, b in zip(T, T[1:])), "last start", T[-1][0], "ref words", len(R))
    print("words per speaker", Counter(k for _, k, _ in ref))
    for name in ("e2e-rnnt.fp32", "e2e-rnnt.int8", "rnnt.fp32"):
        H = hyp(f"out/clip.{name}.json"); al = align(R, [t for t, _, _ in H]); c = Counter(); mins = Counter(); last = 0; terms = []
        for i, j in al:
            if j is not None: last = H[j][1]
            k = "del" if j is None else "ins" if i is None else "ok" if R[i] == H[j][0] else "sub"; c[k] += 1
            if k != "ok": mins[int(last // 60)] += 1
            if i is not None and re.search("[a-z]", R[i]): terms.append((R[i], H[j][0] if j is not None else "-"))
        print(f"\n{name}: hyp {len(H)} WER {100 * (c['sub'] + c['del'] + c['ins']) / len(R):.1f}% ", dict(c), "errors/min", [mins[m] for m in range(10)])
        print(f"  latin terms right {sum(a == b for a, b in terms)}/{len(terms)}; wrong:", Counter((a, b) for a, b in terms if a != b).most_common(60))
