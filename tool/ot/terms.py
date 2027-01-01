"""Term dictionary: rewrites known transliterations. No fuzzy matching on purpose."""
import re
import unicodedata

from .lang import t

HARD = ("а", "у", "ом", "е", "ов", "ам", "ами", "ах")
YOT = ("я", "ю", "ем", "е", "и", "ев", "ям", "ями", "ях")
SOFT = ("я", "ю", "ем", "е", "и", "ей", "ям", "ями", "ях")
FEM = ("ы", "е", "у", "ой")


def endings(v):
    """(stem, endings) for a Cyrillic variant."""
    if v[-1] == "й":
        return v[:-1], YOT
    if v[-1] == "ь":
        return v[:-1], SOFT
    if v[-1] == "а":
        return v[:-1], FEM
    if v[-1] in "еиоуыэюя":
        return v, ()
    # no plural after "г": «гугли» is a verb
    return v, HARD + (("и",) if v[-1] in "кхжшчщ" else () if v[-1] == "г" else ("ы",))


class TermsError(ValueError):
    """A mistake in the dictionary file; the text is meant for the user."""


EDGE = re.compile(r"^(\W*)(.*?)(\W*)$", re.S)
MAX_WORDS = 4


def _n(s):
    return unicodedata.normalize("NFC", s).lower().replace("ё", "е")


def heard(words):
    """Undoes earlier replacements, so that a corrected or deleted term also changes finished transcripts."""
    out = []
    for w in words:
        if w.get("orig_words"):
            out.extend(w["orig_words"])
            continue
        parts = w["orig"].split() if "orig" in w else []
        if not parts:
            out.append(w)
            continue
        step = (w["e"] - w["s"]) / len(parts)
        rest = {k: v for k, v in w.items() if k != "orig"}
        out += [dict(rest, w=p, s=round(w["s"] + i * step, 2), e=round(w["s"] + (i + 1) * step, 2)) for i, p in enumerate(parts)]
    return out


class Terms:
    def __init__(self, path):
        self.forms, self.canon = {}, []
        try:
            lines = open(path, encoding="utf-8-sig").read().splitlines()
        except UnicodeDecodeError:
            raise TermsError(t(f"{path}: строка с непонятными символами. Сохраните словарь в кодировке UTF-8.", f"{path}: unreadable characters. Save the dictionary as UTF-8.")) from None
        for no, line in enumerate(lines, 1):
            line = re.sub(r"(^|\s)#(\s.*|$)", "", re.sub("[\u200b\ufeff]", "", line)).strip()
            if not line:
                continue
            if "=" not in line:
                raise TermsError(t(f"{path}: строка {no}: нет знака «=»", f"{path}: line {no}: no “=” sign"))
            name, variants = (p.strip() for p in line.split("=", 1))
            soft = name.startswith("*")
            name = name.lstrip("* ")
            if not name:
                raise TermsError(t(f"{path}: строка {no}: нет термина перед «=»", f"{path}: line {no}: no term before “=”"))
            self.canon.append(name)
            for v in filter(None, (_n(" ".join(x.split())) for x in variants.split(","))):
                self._add(v, name)
                if soft or not re.search("[а-я]$", v):
                    continue
                stem, ends = endings(v)
                for e in ends:
                    self._add(stem + e, f"{name}'{e}")

    def _add(self, form, out):
        self.forms.setdefault(form, out)

    def _single(self, core):
        """One word; hyphenated words are looked up part by part (апиай-гейтвей -> API-Gateway)."""
        if (hit := self.forms.get(_n(core))) or "-" not in core:
            return hit
        parts = core.split("-")
        new = [self.forms.get(_n(p), p) for p in parts]
        return "-".join(new) if new != parts else None

    def apply(self, words):
        """words: [{'w','s','e',...}] -> (new list, [(before, after)])."""
        out, log, i = [], [], 0
        split = [EDGE.match(w["w"]).groups() for w in words]
        while i < len(words):
            for k in range(min(MAX_WORDS, len(words) - i), 0, -1):
                part = split[i:i + k]
                # a term cannot run across punctuation, a long pause or a change of speaker
                if k > 1 and (any(p[2] for p in part[:-1]) or any(p[0] for p in part[1:])
                              or any(words[j + 1]["s"] - words[j]["e"] > 1.0 or words[j + 1].get("sp") != words[j].get("sp")
                                     for j in range(i, i + k - 1))):
                    continue
                text = " ".join(p[1] for p in part)
                hit = self._single(text) if k == 1 else self.forms.get(_n(text))
                if hit and hit != text:
                    new = dict(words[i], w=part[0][0] + hit + part[-1][2], e=words[i + k - 1]["e"], orig=" ".join(w["w"] for w in words[i:i + k]))
                    if k > 1:
                        new["orig_words"] = words[i:i + k]
                        if any(w.get("overlap") for w in new["orig_words"]):
                            new["overlap"] = True
                    out.append(new)
                    log.append((text, hit))
                    i += k
                    break
            else:
                out.append(words[i])
                i += 1
        return out, log
