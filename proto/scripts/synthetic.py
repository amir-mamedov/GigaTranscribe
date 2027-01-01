"""Generate two scripted smoke tests locally on macOS and a longer timing input."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
import wave

from evaluate import PROTO, digest, freeze, read

SCRIPTS = [
    [
        "Открываем проект на гитхабе и проверяем настройки сервера.",
        "Я обновила докер и перезапустила приложение.",
        "Проверь пожалуйста версию питона и подключение к базе данных.",
        "В журнале всё спокойно, ошибок за неделю не было.",
        "Тогда отправим отчёт в пятницу и обсудим его после обеда.",
        "Хорошо, я добавлю задачу и проверю расписание.",
    ], [
        "Нам надо перенести сервис в кубернетес.",
        "Для этого сначала подготовим новую базу данных.",
        "Вчера в джире появилась задача про обновление сервера.",
        "Я проверю настройки и сообщу результат завтра утром.",
        "Запиши замечания в документ и отправь мне ссылку.",
        "После проверки запустим тесты и сравним время ответа.",
    ],
]
SPELLING = {"гитхабе": "GitHub", "докер": "Docker", "питона": "Python", "кубернетес": "Kubernetes", "джире": "Jira"}


def generate(folder, i, lines):
    pcm = bytearray(8000)
    words, segments = [], []
    with tempfile.TemporaryDirectory() as tmp:
        for j, text in enumerate(lines):
            aiff = str(Path(tmp) / f"{j}.aiff")
            voice = ("Milena", "Lesya")[j % 2]
            subprocess.run(["say", "-v", voice, "-r", str(155 + 10 * i), "-o", aiff, text], check=True)
            data = subprocess.check_output(["ffmpeg", "-v", "error", "-i", aiff, "-ac", "1",
                                            "-ar", "16000", "-f", "s16le", "-"])
            if len(data) < 10000:
                raise ValueError("Check local speech voices")
            start = len(pcm) / 32000
            pcm.extend(data)
            end = len(pcm) / 32000
            segments.append([start, end, j % 2 + 1])
            pcm.extend(bytes(12000))
            for source, target in SPELLING.items():
                text = text.replace(source, target)
            step = (end - start) / len(text.split())
            for k, token in enumerate(text.split()):
                words.append(dict(w=token, s=round(start + k * step, 3),
                                  e=round(start + (k + 1) * step, 3), sp=j % 2 + 1))

    name = f"test{i}"
    for repeats in ((1, 8) if i == 0 else (1,)):
        stem = name if repeats == 1 else "long"
        with wave.open(str(folder / f"{stem}.wav"), "wb") as out:
            out.setparams((1, 2, 16000, 0, "NONE", "NONE"))
            out.writeframes(pcm * repeats)
        print(stem, len(pcm) * repeats / 32000, "seconds")
    ref = folder / f"{name}.ref.json"
    ref.write_text(json.dumps(dict(words=words, segments=segments), ensure_ascii=False), encoding="utf-8")
    audio = folder / f"{name}.wav"
    return dict(id=name, group="voice-pair", split="synthetic", consent="aggregate", annotation="scripted",
                audio=audio.name, audio_sha256=digest(audio), reference=ref.name,
                baseline=f"{name}/{name}.json", rival=f"{name}.whisper.json")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    folder = parser.parse_args().folder
    os.umask(0o077)
    if freeze() != read(PROTO / "freeze.json"):
        raise SystemExit("Check vocabulary and normalization")
    folder.mkdir(parents=True)
    sessions = [generate(folder, i, lines) for i, lines in enumerate(SCRIPTS)]
    (folder / "manifest.json").write_text(json.dumps(dict(freeze=freeze(), sessions=sessions), indent=2))
