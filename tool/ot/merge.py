"""Joins words with speakers and builds the result document."""
import bisect

UNKNOWN = 0
FAR = 1.0  # a word further than this from any speech segment gets no speaker


def assign(words, exclusive, segments):
    ex = sorted(exclusive)
    order, out = {}, []
    starts = [s[0] for s in ex]
    seg = sorted(segments)
    longest = max((b - a for a, b, _ in seg), default=0)
    segstarts = [s[0] for s in seg]
    for w in words:
        t = (w["s"] + w["e"]) / 2
        i = bisect.bisect_right(starts, t)
        near = [(max(s[0] - t, t - s[1], 0), s[2]) for s in ex[max(0, i - 3):i + 2]]
        d, k = min(near, default=(FAR + 1, None))
        active = {s[2] for s in seg[bisect.bisect_left(segstarts, t - longest):bisect.bisect_right(segstarts, t)] if s[1] >= t}
        sp = UNKNOWN if d > FAR else order.setdefault(k, len(order) + 1)
        out.append(dict(w, sp=sp, **({"overlap": True} if len(active) > 1 else {})))
    for a, b, k in ex:
        order.setdefault(k, len(order) + 1)
    for _, _, k in seg:  # a voice may occur only during overlapping speech
        order.setdefault(k, len(order) + 1)
    return out, order


def overlapped(words):
    n = sum("overlap" in w for w in words)
    return n >= 3 or n * 2 > len(words)


def turns(words, max_words=60, max_gap=30.0):
    res = []
    for w in words:
        t = res[-1] if res else None
        if (t is None or t["speaker"] != w["sp"] or w["s"] - t["end"] > max_gap
                or (len(t["words"]) >= max_words and t["words"][-1]["w"][-1:] in ".?!")):
            res.append({"speaker": w["sp"], "start": w["s"], "end": w["e"], "words": [w]})
        else:
            t["words"].append(w)
            t["end"] = w["e"]
    for t in res:
        t["text"] = " ".join(w["w"] for w in t["words"])
        t["overlap"] = overlapped(t["words"])
    return res
