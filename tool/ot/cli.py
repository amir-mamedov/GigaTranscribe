import argparse, errno, fcntl, hashlib, json, os, re, shutil, signal, socket, subprocess, sys, threading, time

from . import formats, revision
from .lang import t
from .terms import Terms, TermsError, heard

BUNDLE = os.path.dirname(sys.prefix)  # the installed tree: python/, bin/, models/
GIGAAM = os.path.join(BUNDLE, "models/gigaam-v4-rnnt")
SPEAKRS = os.path.join(BUNDLE, "models/speakrs")
TERMS = os.environ.get("OT_TERMS", "")
RESULTS = os.path.join(os.environ.get("OT_HOME") or os.path.expanduser("~"), "Transcripts")
VERSION = 1


class Stop(Exception):
    pass


class SyncConfirmation(Stop):
    pass


def network_blocked():
    """connect() on a UDP socket sends nothing; the sandbox must refuse it with EPERM."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("192.0.2.1", 9))  # TEST-NET address, never routed
    except OSError as e:
        return e.errno == errno.EPERM
    finally:
        s.close()
    return False


def confined():
    """None if the sandbox profile is really in force: no network, no foreign files, no foreign programs."""
    if not network_blocked():
        return t("сеть не заблокирована", "the network is not blocked")
    try:
        os.listdir(os.path.dirname(RESULTS))
        return t("открыт доступ к личной папке", "your home folder is readable")
    except PermissionError:
        pass
    try:
        subprocess.run(["/usr/bin/true"])
        return t("разрешён запуск других программ", "other programs can be started")
    except PermissionError:
        return None


def write(path, text, final=True):
    tmp = path + ".part" if final else path
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    if final:
        os.replace(tmp, path)


def say(msg, end="\n"):
    print(msg, end=end, file=sys.stderr, flush=True)


def bar(label):
    last = [0.0]

    def f(x):
        if os.environ.get("OT_TTY") == "1" and (time.time() - last[0] > .5 or x >= 1):
            last[0] = time.time()
            say(f"\r{label}: {x:4.0%}", end="\n" if x >= 1 else "")
    return f


# --- stages run in child processes so that each model's memory is released ---

def stage(argv):
    kind, work, *a, out_name = argv
    from . import media
    wav = os.path.join(work, "audio.wav")
    if kind == "diar":
        from .diar import diarize, single_voice
        if a[0] == "1":
            out = single_voice(media.duration(wav))
        else:
            out = diarize(media.load(wav), SPEAKRS, None if a[0] == "auto" else int(a[0]),
                          lambda n: say(t(f"Спикеры: прогон {n}…", f"Speakers: pass {n}…")))
    else:
        from .asr import recognize
        out = recognize(wav, GIGAAM, bar(t("Распознавание", "Transcribing")))
    write(os.path.join(work, out_name), json.dumps(out, ensure_ascii=False))


def child(kind, work, *args):
    # Core ML compiles into a cache in the home folder and trusts what it finds there: give it an empty one each time.
    if shutil.disk_usage(work).free < 300e6:
        raise Stop(t("Мало места на диске: для временных файлов нужно хотя бы 300 МБ. Освободите место и запустите снова.", "Not enough disk space: temporary files need at least 300 MB. Free some space and start again."))
    home = os.path.join(work, "home")
    shutil.rmtree(home, ignore_errors=True)
    os.makedirs(os.path.join(home, "tmp"))
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, TMPDIR=os.path.join(home, "tmp"), OT_HOME=os.path.dirname(RESULTS))
    p = subprocess.Popen([sys.executable, "-I", "-B", "-X", "utf8", "-m", "ot", "--stage", kind, work, *args], env=env)
    try:
        code = p.wait()
    except BaseException:
        p.kill()  # results are written atomically, so nothing can be left half-done
        p.wait()
        raise
    finally:
        shutil.rmtree(home, ignore_errors=True)
    if code:
        raise Stop(t("Этап завершился с ошибкой. Готовые этапы сохранены, повторный запуск продолжит с этого места.", "A stage failed. Finished stages are saved, and the next run continues from there."))


def save(doc, folder, stem, kinds, before=None):
    """All new texts are on disk before the first old file changes; the .json goes last, so an interrupted run can be repeated."""
    base = os.path.join(folder, stem)
    texts = [(k, formats.ALL[k](doc)) for k in dict.fromkeys(kinds)] + [("json", json.dumps(doc, ensure_ascii=False, indent=1))]
    try:
        for k, text in texts:
            write(f"{base}.{k}.part", text, final=False)
    except OSError:
        for k, _ in texts:
            if os.path.exists(f"{base}.{k}.part"):
                os.unlink(f"{base}.{k}.part")
        raise
    if before is not None:
        entries = {k: (revision.digest(f"{base}.{k}"), revision.digest(f"{base}.{k}.part")) for k, _ in texts}
        before()
        write(base + ".json.pending", json.dumps(entries))
        revision.recover(base)
        return
    for k, _ in texts:
        os.replace(f"{base}.{k}.part", f"{base}.{k}")


def synced(path):
    p = os.path.realpath(path) + "/"
    return any(x in p for x in ("/Library/Mobile Documents/", "/Library/CloudStorage/", "/Dropbox/"))


def check_sync(folder, allow):
    if not allow and synced(folder):
        raise SyncConfirmation(t("Папка результатов синхронизируется с облаком. Для подтверждения укажите --allow-synced.", "The results folder is synced to a cloud. Confirm with --allow-synced."))


def plan(o):
    """What the launcher has to open for this run: (mode, input, folder, work key, result name)."""
    if o.doctor:
        return "doctor", "", "", "", ""
    data = "/System/Volumes/Data"  # another spelling of the same paths, unknown to the sandbox rules
    src, out = (p[len(data):] if p.startswith(data + "/") else p for p in (os.path.realpath(o.file), os.path.realpath(o.out)))
    if re.search(r"[\x00-\x1f]", src + out):
        raise Stop(t("В пути есть управляющие символы, переименуйте файл или папку.", "The path contains control characters. Rename the file or folder."))
    if not os.path.isfile(src):
        raise Stop(t("Файл не найден.", "File not found."))
    if o.rename or o.update_terms:
        if not src.endswith(".json"):
            raise Stop(t("Укажите файл результата .json.", "Give the .json file of a result."))
        check_sync(os.path.dirname(src), o.allow_synced)
        return "rename", src, os.path.dirname(src), "", ""
    if o.length:
        return "length", src, "", "", ""
    check_sync(out, o.allow_synced)
    if not os.path.isdir(out):
        raise Stop(t("Папка результатов не найдена.", "Results folder not found."))
    st = os.stat(src)
    key = hashlib.sha256(f"{VERSION}|{src}|{st.st_size}|{st.st_mtime_ns}".encode()).hexdigest()[:16]
    # The window skips hidden result folders.
    stem = os.path.splitext(os.path.basename(src))[0].lstrip(".")
    return "run", src, out, key, stem[:200] or "recording"


def transcribe(o, kinds):
    from . import media
    from .merge import assign
    _, src, out, key, stem = plan(o)
    terms = Terms(TERMS)  # a typo in the dictionary should stop the run now, not after 10 minutes
    if key != os.environ.get("OT_KEY"):
        raise Stop(t("Запись ещё меняется. Дождитесь, пока она сохранится, и запустите снова.", "The recording is still changing. Wait until it is saved and start again."))
    work = os.path.join(out, ".transcribe-work", key)  # created by the launcher
    lock = open(os.path.join(work, "lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        raise Stop(t("Эта запись уже обрабатывается в другом окне.", "This recording is already being processed in another window."))
    wav = os.path.join(work, "audio.wav")
    t0 = time.time()
    damage = wav + ".damaged"
    if not os.path.exists(wav):
        say(t("Извлекаю звук…", "Extracting the sound…"))
        try:
            # Publish the cached WAV only once its warning is ready for a resumed run.
            decoded = wav + ".decoded"
            if media.to_wav(src, decoded):
                write(damage, "1")
            elif os.path.exists(damage):
                os.unlink(damage)
            os.replace(decoded, wav)
        except media.MediaError as e:
            if os.path.exists(decoded + ".part"):
                os.unlink(decoded + ".part")
            raise Stop(str(e))
        if plan(o)[3] != key:
            os.unlink(wav)
            raise Stop(t("Запись изменилась во время обработки. Дождитесь, пока она сохранится, и запустите снова.", "The recording changed while it was processed. Wait until it is saved and start again."))
    dur = media.duration(wav)
    dfile, afile = f"diar-{o.speakers}.json", "asr.json"
    if not os.path.exists(os.path.join(work, dfile)):
        child("diar", work, str(o.speakers), dfile)
    t1 = time.time()
    if not os.path.exists(os.path.join(work, afile)):
        child("asr", work, afile)
    t2 = time.time()
    diar, words = (json.load(open(os.path.join(work, f), encoding="utf-8")) for f in (dfile, afile))
    words, order = assign(words, diar["exclusive"], diar["segments"])
    words, changed = terms.apply(words)
    warnings = []
    if os.path.exists(damage):
        warnings.append(t("Запись повреждена. Использован восстановленный звук, часть речи может отсутствовать.",
                          "The recording is damaged. Recovered audio was used. Some speech may be missing."))
    if o.speakers != "auto" and diar["found"] != o.speakers:
        warnings.append(t(f"Задано спикеров: {o.speakers}, а разделить удалось {diar['found']}. Проверьте подписи спикеров.", f"Speakers asked for: {o.speakers}, told apart: {diar['found']}. Check the speaker labels."))
    if not words:
        warnings.append(t("Речь не распознана.", "No speech recognized."))
    names = {str(i): t(f"Спикер {i}", f"Speaker {i}") for i in order.values()}
    if any(w["sp"] == 0 for w in words):
        names["0"] = t("Неизвестно", "Unknown")
    doc = {"version": VERSION, "lang": t("ru", "en"), "source": {"name": os.path.basename(src), "duration": round(dur, 2)},
           "settings": {"speakers": o.speakers, "precision": "int8", "speaker_threshold": diar["keep"]},
           "speakers": dict(sorted(names.items())), "warnings": warnings,
           "segments": [[a, b, order[k]] for a, b, k in diar["segments"]], "words": words}
    result = os.path.join(work, "result")  # the launcher moves it next to the recordings
    shutil.rmtree(result, ignore_errors=True)
    os.mkdir(result, 0o700)
    save(doc, result, stem, kinds)
    for w in warnings:
        say(t("Внимание: ", "Note: ") + w)
    say(t(f"Готово: {dur / 60:.0f} мин записи, слов {len(words)}, исправлено терминов {len(changed)}. "
          f"Спикеры {t1 - t0:.0f} с, распознавание {t2 - t1:.0f} с.",
          f"Done: {dur / 60:.0f} min of recording, {len(words)} words, {len(changed)} terms corrected. "
          f"Speakers {t1 - t0:.0f} s, transcribing {t2 - t1:.0f} s."))


def revise(o, kinds):
    """--rename and --update-terms: change a finished result without recognizing it again."""
    _, o.file, *_ = plan(o)
    try:
        with revision.locked(o.file[:-5]):
            revise_locked(o, kinds)
    except revision.Busy:
        raise Stop(t("Эту расшифровку уже редактируют. Повторите позже.", "This transcript is being edited. Try again later."))
    except revision.Conflict:
        raise Stop(t("Конфликт при восстановлении. Скопируйте всю папку, сравните файлы с их версиями .part. Чтобы оставить текущий JSON, переместите соответствующий .json.pending и файлы .part из папки и повторите правку.",
                     "Recovery conflict. Back up the entire folder and compare files with their .part versions. To keep the current JSON, move the matching .json.pending and .part files out of the folder and retry the edit."))


def revise_locked(o, kinds):
    try:
        with open(o.file, encoding="utf-8") as f:
            doc = json.load(f)
    except ValueError:
        doc = None
    if not isinstance(doc, dict) or doc.get("version") != VERSION or {"source", "speakers", "warnings", "segments", "words"} - set(doc):
        raise Stop(t("Это не файл результата transcribe.", "This is not a result of transcribe."))
    base = o.file[:-5]
    folder, stem = os.path.split(base)
    aside = lambda k: t(f"{base} (ваши правки).{k}", f"{base} (your edits).{k}")
    # a file moved aside by an interrupted run has to come back
    have = [k for k in formats.ALL if any(os.path.exists(f"{base}{x}.{k}") for x in ("", " (ваши правки)", " (your edits)"))]

    def modified(kind):
        try:
            with open(f"{base}.{kind}", encoding="utf-8", errors="replace") as f:
                text = f.read()
        except FileNotFoundError:
            return False
        render = formats.ALL[kind]
        if text == render(doc):
            return False
        return kind not in ("srt", "rttm") or text != render(doc, legacy=True)

    edited = [k for k in have if modified(k)]
    requested = set(kinds) if o.formats else set()
    if o.update_terms:
        old = {(w["s"], w["w"]) for w in doc["words"] if "orig" in w}
        doc["words"], _ = Terms(TERMS).apply(heard(doc["words"]))
        changed = {s for s, _ in old ^ {(w["s"], w["w"]) for w in doc["words"] if "orig" in w}}
        say(t(f"Исправлено терминов: {len(changed)}.", f"Terms corrected: {len(changed)}."))
        if not changed and not o.rename and requested.issubset(have):
            print(folder or ".")
            return
    for part in o.rename.split(",") if o.rename else ():
        k, _, v = (x.strip() for x in part.partition("="))
        if k not in doc["speakers"] or not v or re.search(r"[\x00-\x1f]", v):
            raise Stop(t(f"Не понимаю «{part.strip()}». Пример: --rename \"1=Анна,2=Борис\". Есть спикеры: {', '.join(doc['speakers'])}.", f"Cannot read “{part.strip()}”. Example: --rename \"1=Anna,2=Boris\". Speakers: {', '.join(doc['speakers'])}."))
        doc["speakers"][k] = v

    def keep_edited():
        for k in edited:  # corrected by hand: keep that version next to the new one
            n, keep = 1, aside(k)
            while os.path.exists(keep):
                n, keep = n + 1, t(f"{base} (ваши правки {n + 1}).{k}", f"{base} (your edits {n + 1}).{k}")
            # Leave the original in place until the complete revision is ready.
            with open(f"{base}.{k}", "rb") as src, open(keep, "xb") as dst:
                shutil.copyfileobj(src, dst)
                dst.flush()
                os.fsync(dst.fileno())
            say(t(f"Файл .{k} был исправлен вручную, он сохранён как «{os.path.basename(keep)}».", f"The .{k} file had been edited by hand. It is kept as “{os.path.basename(keep)}”."))
    save(doc, folder or ".", stem, sorted(set(have) | requested), keep_edited)
    print(folder or ".")


def doctor(installation_only=False):
    from . import media
    ok = True

    def check(label, good, hint=""):
        nonlocal ok
        ok &= bool(good)
        print(f"{'✓' if good else '✗'} {label}" + ("" if good else f": {hint}"))
    check(t("Файлы программы проверены по контрольным суммам", "Program files match their checksums"), True)  # the launcher stops earlier otherwise
    check(t("Песочница: нет сети, личных файлов и чужих программ", "Sandbox: no network, no personal files, no other programs"), not confined(), t("запускайте через transcribe", "start it through transcribe"))
    check("ffmpeg", os.access(media.FFMPEG, os.X_OK) and os.access(media.FFPROBE, os.X_OK), media.FFMPEG)
    for f in ("v4_rnnt_encoder.int8.onnx", "v4_rnnt_e2e_decoder.int8.onnx", "v4_rnnt_e2e_joint.int8.onnx", "v4_rnnt_e2e_vocab.txt"):
        check(t(f"Модель {f}", f"Model {f}"), os.path.isfile(os.path.join(GIGAAM, f)), t("нет файла", "file missing"))
    check(t("Модель спикеров", "Speaker model"), os.path.isfile(os.path.join(SPEAKRS, "manifest.json")), t("нет файла", "file missing"))
    if installation_only:
        return 0 if ok else 1
    try:
        check(t(f"Словарь: {len(Terms(TERMS).canon)} терминов", f"Dictionary: {len(Terms(TERMS).canon)} terms"), True)
    except (OSError, ValueError) as e:
        check(t("Словарь", "Dictionary"), False, str(e))
    free = shutil.disk_usage(os.path.expanduser("~")).free / 1e9
    check(t(f"Свободно на диске {free:.0f} ГБ", f"Free disk space: {free:.0f} GB"), free > 2, t("нужно хотя бы 2 ГБ", "at least 2 GB needed"))
    return 0 if ok else 1


def speakers(v):
    if v == "auto":
        return v
    if v.isdigit() and 1 <= int(v) <= 20:
        return int(v)
    raise argparse.ArgumentTypeError(t("число от 1 до 20 или auto", "a number from 1 to 20 or auto"))


def main():
    os.umask(0o077)
    why = confined()
    if why:
        say(t(f"Остановлено: {why}. Запускайте программу через transcribe.", f"Stopped: {why}. Start the program through transcribe."))
        return 3
    if sys.argv[1:2] == ["--stage"]:
        signal.signal(signal.SIGINT, signal.SIG_DFL)  # stop at once, even inside a long model call
        try:
            stage(sys.argv[2:])
            return 0
        except Exception as e:  # no traceback: it could contain private data
            say(t(f"Ошибка этапа: {type(e).__name__}", f"Stage error: {type(e).__name__}"))
            return 1
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    parent = os.getppid()

    def watch():  # if the launcher is killed, stop too
        while os.getppid() == parent:
            time.sleep(1)
        os.kill(os.getpid(), signal.SIGTERM)
    threading.Thread(target=watch, daemon=True).start()
    p = argparse.ArgumentParser(prog="transcribe", description=t("Расшифровка записи на этом Mac, без сети.", "Transcribes a recording on this Mac, without the network."))
    p.add_argument("file", nargs="?", help=t("запись или, с --rename и --update-terms, файл результата .json", "a recording or, with --rename and --update-terms, the .json of a result"))
    p.add_argument("--speakers", type=speakers, default=2, help=t("сколько человек говорит: число или auto (по умолчанию 2)", "how many people speak: a number or auto (default 2)"))
    p.add_argument("--formats", help=t("через запятую: ", "comma separated: ") + ",".join(formats.ALL) + t(" (по умолчанию все; JSON создаётся всегда)", " (default all; JSON is always written)"))
    p.add_argument("--out", default=RESULTS, help=t("папка результатов (по умолчанию ~/Transcripts)", "results folder (default ~/Transcripts)"))
    p.add_argument("--allow-synced", action="store_true", help=t("разрешить папку, которая синхронизируется с облаком", "allow a folder that is synced to a cloud"))
    p.add_argument("--rename", metavar=t("1=Имя,2=Имя", "1=Name,2=Name"), help=t("подписать спикеров без повторного распознавания", "name the speakers without recognizing again"))
    p.add_argument("--update-terms", action="store_true", help=t("применить словарь к готовому результату .json", "apply the dictionary to a finished .json"))
    p.add_argument("--length", action="store_true", help=t("показать длину записи в секундах", "print the length of a recording in seconds"))
    p.add_argument("--doctor", action="store_true", help=t("проверить установку", "check the installation"))
    p.add_argument("--installation-only", action="store_true", help=argparse.SUPPRESS)
    argv = sys.argv[1:]
    planning = argv[:1] == ["--plan"]
    o = p.parse_args(argv[planning:])
    if o.doctor and not planning:
        return doctor(o.installation_only)
    if not o.file and not o.doctor:
        p.error(t("укажите файл", "give a file"))
    kinds = [k.strip() for k in o.formats.split(",")] if o.formats else list(formats.ALL)
    if set(kinds) - set(formats.ALL) - {"json"}:
        p.error(t("неизвестный формат, есть: ", "unknown format, choose from: ") + ", ".join(formats.ALL))
    kinds = [k for k in kinds if k != "json"]
    here = os.environ.get("OT_CWD", ".")
    o.out, o.file = (os.path.join(here, os.path.expanduser(x or "")) for x in (o.out, o.file))
    try:
        signal.signal(signal.SIGINT, signal.default_int_handler)
        if planning:
            sys.stdout.write("\0".join(("OTPLAN", *plan(o))))
            return 0
        if o.length:
            from . import media
            n = media.length(plan(o)[1])
            print("" if n is None else round(n, 1))
            return 0 if n else 1
        revise(o, kinds) if o.rename or o.update_terms else transcribe(o, kinds)
    except SyncConfirmation as e:
        say(str(e))
        return 5  # The window can ask for consent and retry this edit.
    except (Stop, TermsError) as e:
        say(str(e))
        return 1
    except OSError as e:
        why = {errno.ENOENT: t("файл или папка не найдены", "file or folder not found"), errno.EACCES: t("нет доступа", "no access"), errno.EPERM: t("нет доступа", "no access"),
               errno.ENOSPC: t("закончилось место на диске", "the disk is full")}.get(e.errno, type(e).__name__)
        say(t(f"Ошибка: {why}", f"Error: {why}") + (f": {e.filename}" if e.filename else "") + ".")
        return 1
    except Exception as e:  # no traceback: it could contain private data
        say(t(f"Ошибка: {type(e).__name__}", f"Error: {type(e).__name__}"))
        return 1
    except KeyboardInterrupt:
        say(t("\nПрервано. Звук и готовые этапы остались в скрытой папке .transcribe-work рядом с результатами: "
              "повторный запуск продолжит с этого места. Через 7 дней следующий запуск их удалит.",
              "\nInterrupted. The sound and the finished stages are in the hidden folder .transcribe-work next to the results: "
              "the next run continues from there. After 7 days a later run deletes them."))
        return 130
    return 0
