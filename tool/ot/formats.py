"""TXT, Markdown, SRT and RTTM, all built from the JSON document."""
from .merge import overlapped, turns


def _t(doc, ru, en):
    """The language a result was made in, so that a later change of the setting does not look like an edit by hand."""
    return en if doc.get("lang", "ru") == "en" else ru


def name(doc, sp):
    return doc["speakers"].get(str(sp), _t(doc, "Неизвестно", "Unknown"))


def clock(t, ms=False):
    n = round(t * 1000)
    h, m, s = n // 3600000, n // 60000 % 60, n // 1000 % 60
    return f"{h:02d}:{m:02d}:{s:02d}" + (f",{n % 1000:03d}" if ms else "")


def _note(doc, t):
    return _t(doc, " (говорят одновременно)", " (speaking at the same time)") if t["overlap"] else ""


def txt(doc):
    return "\n\n".join(f"[{clock(t['start'])}] {name(doc, t['speaker'])}{_note(doc, t)}: {t['text']}" for t in turns(doc["words"])) + "\n"


def md(doc):
    esc = lambda s: "".join("\\" + c if c in "\\`*_[]<>#|" else c for c in s)
    out = [f"# {esc(doc['source']['name'])}", "", _t(doc, "Длительность", "Duration") + f" {clock(doc['source']['duration'])}. " + _t(doc, "Спикеры: ", "Speakers: ") +
           ", ".join(esc(v) for v in doc["speakers"].values()) + ".", ""]
    out += [f"> {esc(w)}\n" for w in doc["warnings"]]
    for t in turns(doc["words"]):
        out += [f"**{esc(name(doc, t['speaker']))}** · {clock(t['start'])}{_note(doc, t)}", "", esc(t["text"]), ""]
    return "\n".join(out)


def srt(doc, legacy=False):
    cues, cur = [], []

    def flush():
        if cur:
            cues.append((cur[0]["s"], max(cur[-1]["e"], cur[0]["s"] + .7), cur[0]["sp"], " ".join(w["w"] for w in cur), {"overlap": overlapped(cur)}))
            cur.clear()
    for w in doc["words"]:
        if cur and (w["sp"] != cur[0]["sp"] or w["s"] - cur[-1]["e"] > 1.5 or w["e"] - cur[0]["s"] > 6
                    or sum(len(x["w"]) + 1 for x in cur) + len(w["w"]) > 84):
            flush()
        cur.append(w)
        if w["w"][-1:] in ".?!" and sum(len(x["w"]) + 1 for x in cur) > 40:
            flush()
    flush()
    out = []
    previous_end = 0
    for i, (a, b, sp, text, t) in enumerate(cues):
        # Shift colliding cues only as far as the preceding minimum duration.
        if not legacy:
            a = max(a, previous_end)
        if i + 1 < len(cues):
            b = min(b, cues[i + 1][0])
        if not legacy or i + 1 < len(cues):
            b = previous_end = max(a + .05, b)
        out.append(f"{i + 1}\n{clock(a, True)} --> {clock(b, True)}\n{name(doc, sp)}{_note(doc, t)}: {text}\n")
    return "\n".join(out)


def rttm(doc, legacy=False):
    labels = {sp: "_".join(name(doc, sp).split()) for _, _, sp in doc["segments"]}
    if legacy:
        labels = {sp: name(doc, sp).replace(" ", "_") for sp in labels}
    elif len(set(labels.values())) != len(labels):
        labels = {sp: f"spk{sp}_{label}" for sp, label in labels.items()}
    return "".join(f"SPEAKER audio 1 {a:.3f} {b - a:.3f} <NA> <NA> {labels[sp]} <NA> <NA>\n" for a, b, sp in doc["segments"])


ALL = {"txt": txt, "md": md, "srt": srt, "rttm": rttm}
