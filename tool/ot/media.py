"""Input decoding. ffmpeg gets a fixed list of containers, local files only, no shell."""
import json, os, subprocess, sys, wave

from .lang import t

BIN = os.path.join(os.path.dirname(sys.prefix), "bin")
FFMPEG, FFPROBE = os.path.join(BIN, "ffmpeg"), os.path.join(BIN, "ffprobe")
EXT = {".wav", ".mp3", ".m4a", ".aac", ".flac", ".ogg", ".opus", ".mp4", ".m4v", ".mov", ".mkv", ".webm"}
SAFE = ["-protocol_whitelist", "file,pipe",
        "-format_whitelist", "wav,mp3,aac,flac,ogg,matroska,webm,mov,mp4,m4a,3gp,3g2,mj2"]
SR = 16000


class MediaError(Exception):
    pass


def to_wav(src, dst):
    if os.path.splitext(src)[1].lower() not in EXT:
        raise MediaError(t(f"Неподдерживаемый тип файла. Подходят: {', '.join(sorted(EXT))}", f"Unsupported file type. Supported: {', '.join(sorted(EXT))}"))
    url = "file:" + src
    p = subprocess.run([FFPROBE, "-v", "error", *SAFE, "-select_streams", "a", "-show_entries", "stream=index",
                        "-of", "json", url], capture_output=True, text=True)
    if p.returncode:
        raise MediaError(t("Файл не читается: он повреждён, это не аудио и не видео или к нему нет доступа.", "The file cannot be read: it is damaged, not audio or video, or not accessible."))
    if not json.loads(p.stdout or "{}").get("streams"):
        raise MediaError(t("В файле нет звуковой дорожки.", "The file has no sound track."))
    tmp = dst + ".part"
    p = subprocess.run([FFMPEG, "-nostdin", "-v", "level+warning", "-y", *SAFE, "-i", url, "-map", "0:a:0", "-vn", "-sn", "-dn",
                        "-map_metadata", "-1", "-ac", "1", "-ar", str(SR), "-c:a", "pcm_s16le", "-f", "wav", tmp],
                       capture_output=True, text=True)
    if p.returncode or "No space left" in p.stderr:
        if os.path.exists(tmp):
            os.unlink(tmp)
        if "No space left" in p.stderr:
            raise MediaError(t("Закончилось место на диске.", "The disk is full."))
        raise MediaError(t("Ошибка декодирования. Проверьте целостность записи.",
                           "Decoding failed. Check the recording for damage."))
    if not os.path.exists(tmp) or os.path.getsize(tmp) < SR:
        raise MediaError(t("ffmpeg не смог извлечь звук, или запись короче половины секунды.", "ffmpeg could not extract the sound, or the recording is shorter than half a second."))
    # Even a sample-aligned cut can produce only a packet warning.
    log = p.stderr.lower()
    damaged = any(s in log for s in ("[error]", "[fatal]", "corrupt", "truncat"))
    os.replace(tmp, dst)
    return damaged


def length(src):
    """Seconds as the file itself states them, without decoding; None if it does not say."""
    if os.path.splitext(src)[1].lower() not in EXT:
        return None
    # It starts as soon as a file is chosen, so a file made to waste time or memory must not get much of either.
    try:
        p = subprocess.run([FFPROBE, "-v", "error", "-max_alloc", "100000000", *SAFE, "-show_entries", "format=duration", "-of", "json", "file:" + src],
                           capture_output=True, text=True, timeout=10)
        s = float(json.loads(p.stdout)["format"]["duration"])
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired):
        return None
    return s if 0 < s < 1e6 else None


def load(path):
    import numpy as np
    with wave.open(path) as w:
        return np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768


def duration(path):
    with wave.open(path) as w:
        return w.getnframes() / w.getframerate()
