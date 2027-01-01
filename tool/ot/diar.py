"""Stage: who speaks when (speakrs, Core ML). Voice embeddings stay inside the library and are never written."""
import math
import os
from collections import Counter

DEFAULT_KEEP = 1e-7
START_KEEP = 0.1
MAX_RUNS = 6


def fit_threshold(run, want):
    """run(keep) -> (speaker count, result). Raising keep only removes speakers.
    Returns (count, result) with count == want, or the closest result found."""
    if want is None:
        return run(DEFAULT_KEEP)
    keep = START_KEEP if want == 2 else DEFAULT_KEEP
    lo, hi, best = None, None, None  # lo: too many speakers, hi: too few
    for _ in range(MAX_RUNS):
        n, res = run(keep)
        if best is None or (abs(n - want), n < want) < (abs(best[0] - want), best[0] < want):
            best = (n, res)
        if n == want:
            break
        if n > want:
            lo = keep
        else:
            hi = keep
            if keep <= DEFAULT_KEEP:
                break  # the model itself hears fewer voices; the threshold cannot add any
        if lo is None:
            keep = DEFAULT_KEEP
        elif hi is None:
            keep = 0.03 if lo <= DEFAULT_KEEP else min(lo * 2, 0.9)
            if keep <= lo:
                break
        else:
            keep = math.sqrt(max(lo, 1e-3) * hi)
    return best


def single_voice(duration):
    segments = [[0.0, duration, "A"]]
    return {"found": 1, "keep": None, "runs": 0, "segments": segments, "exclusive": segments}


def diarize(samples, model_dir, want, progress):
    if want == 1:
        return single_voice(len(samples) / 16000)
    import speakrs
    man = speakrs.ModelManifest.from_json(open(os.path.join(model_dir, "manifest.json")).read())
    pipe = speakrs.Pipeline.from_prepared(
        speakrs.prepare("coreml", model_dir=model_dir, manifest=man),
        runtime_config=speakrs.RuntimeConfig(coreml_segmentation_batch=1))
    runs = 0

    def run(keep):
        nonlocal runs
        runs += 1
        progress(runs)
        cfg = speakrs.PipelineConfig(clustering=speakrs.ClusteringConfig(speaker_keep_threshold=keep))
        r = pipe.diarize_samples(samples, pipeline_config=cfg)
        return len({s.speaker for s in r.segments}), (keep, r)

    n, (keep, r) = fit_threshold(run, want)
    pack = lambda ss: [[round(s.start, 3), round(s.end, 3), s.speaker] for s in ss]
    return {"found": n, "keep": keep, "runs": runs, "segments": pack(r.segments), "exclusive": pack(r.exclusive_segments)}


def speech_seconds(segments):
    c = Counter()
    for a, b, k in segments:
        c[k] += b - a
    return c
