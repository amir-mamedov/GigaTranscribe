import AppKit
import SwiftUI

/// Formats the recognizer accepts: EXT in ot/media.py.
let mediaTypes = ["aac", "flac", "m4a", "m4v", "mkv", "mov", "mp3", "mp4", "ogg", "opus", "wav", "webm"]

/// Output of the recognizer on its way to the window. However much it prints, the window gets at most ten short updates a second.
private final class Mailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var status: (String, Double?)?, notes: [String] = [], total = 0, scheduled = false

    /// true if a delivery has to be scheduled
    func put(_ raw: String) -> Bool {
        let line = String(raw.prefix(500)).trimmed
        if line.isEmpty { return false }
        lock.lock(); defer { lock.unlock() }
        if let m = line.wholeMatch(of: #/(.+): +(\d{1,3})%/#), let n = Double(m.2) { status = (String(m.1) + "…", min(n / 100, 1)) }
        else if line.hasSuffix("…") { status = (line, nil) }
        else if total < 200 { notes.append(line); total += 1 }
        defer { scheduled = true }
        return !scheduled
    }
    func take() -> ((String, Double?)?, [String]) {
        lock.lock(); defer { status = nil; notes = []; scheduled = false; lock.unlock() }
        return (status, notes)
    }
}

/// Runs the sandboxed recognizer and holds the state of the window.
/// The app itself opens no network connections; recordings are read only by the recognizer.
@MainActor final class Model: ObservableObject {
    enum Tab: Hashable { case run, transcripts, hints, dictionary, about }
    /// Follows macOS until the user chooses.
    enum Look: String, CaseIterable { case system, light, dark }
    struct Recent: Identifiable, Equatable { let json: URL; let made: Date; var id: URL { json }; var name: String { json.deletingLastPathComponent().lastPathComponent } }
    /// done: the .json and what the recognizer said
    enum Phase: Equatable { case idle, running, done(URL, [String]), failed(String), stopped
        var json: URL? { if case .done(let u, _) = self { return u }; return nil }
    }
    struct Edit: Identifiable { let id = UUID(); var old: Term?; var term: Term; var hint: Suggestion?; var broken: String? }

    struct Naming: Identifiable { let id = UUID(); let json: URL; let voices: [Voice]; let lang: String?; var names: [Int: String] }
    struct Note: Equatable { let json: URL; let text: String }

    @Published var tab = Tab.run
    @Published var file: URL?
    @Published var speakers = 2
    @Published var unknownSpeakers = false
    @Published var names = [String](repeating: "", count: 20)   // typed before the start, in any order
    @Published private(set) var usedNames: [String] = []       // from earlier transcripts, to pick instead of typing
    @Published var naming: Naming?
    @Published private(set) var nameNote: Note?
    @Published private(set) var renaming = false
    private var proposed: [String] = []   // names typed for the recording that was processed last
    private var waiting: URL?             // its «Кто есть кто» opens when the term editor is closed
    @Published private(set) var phase = Phase.idle
    @Published private(set) var status = ""
    @Published private(set) var progress: Double?
    @Published private(set) var length: Double?      // of the chosen recording, seconds
    @Published private(set) var measuring = false
    private var ruler: Process?
    private(set) var began = awake()                 // of the run
    private var textBegan: Double?, heardVoices = false

    @Published private(set) var glossary = Glossary(text: "")
    @Published private(set) var results: [URL] = []
    @Published private(set) var recent: [Recent] = []
    @Published var result: URL? {
        didSet {
            guard result != oldValue else { return }
            cancelNaming()
            hints = []; correctable = 0; fixNote = nil; findHints()
        }
    }
    @Published private(set) var scanning = false
    @Published private(set) var loadingSpeakers = false
    @Published private(set) var hints: [Suggestion] = []
    @Published private(set) var hintsProblem: String?
    @Published private(set) var searching = false
    @Published private(set) var correctable = 0   // places in this transcript that the dictionary would change
    @Published private(set) var fixing = false
    @Published var fixNote: String?
    @Published var edit: Edit? { didSet { if edit == nil, let j = waiting { waiting = nil; DispatchQueue.main.async { [weak self] in self?.nameSpeakers(j) } } } }
    /// Chosen in the window, otherwise the language of macOS. The launcher reads the same setting.
    @Published var russian = isRussian { didSet {
        isRussian = russian
        UserDefaults.standard.set(russian ? "ru" : "en", forKey: "language")
        UserDefaults.standard.set([russian ? "ru" : "en"], forKey: "AppleLanguages")   // menus and system dialogs, from the next start
    } }
    @Published var look = Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .system { didSet {
        UserDefaults.standard.set(look.rawValue, forKey: "look"); applyLook()
    } }
    @Published var error: String?

    let bundle: URL, home: URL
    private let terms: GlossaryFile
    @Published private var job: Process?
    private let spellingAvailable: @MainActor () -> Bool
    private var search: Task<Void, Never>?
    private var scan, loadNames, loadSpeakers: Task<Void, Never>?
    private var completed: (path: String, notes: [String], took: Double?)?
    private var activity: NSObjectProtocol?
    var folder: URL { home.appendingPathComponent("Transcripts") }

    init(bundle: URL, home: URL, spellingAvailable: @escaping @MainActor () -> Bool = { russianAvailable }) {
        self.spellingAvailable = spellingAvailable
        self.bundle = bundle
        self.home = home
        terms = GlossaryFile(url: home.appendingPathComponent("Transcripts/terms.txt"), template: bundle.appendingPathComponent("terms.default.txt"))
        reload()
    }

    var busy: Bool { job != nil || phase == .running }

    func applyLook() { NSApp?.appearance = look == .system ? nil : NSAppearance(named: look == .dark ? .darkAqua : .aqua) }

    // MARK: recognition

    func choose(_ url: URL) {
        guard !busy else { return }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), !dir.boolValue, mediaTypes.contains(url.pathExtension.lowercased()) else {
            error = L("Это не запись. Подходят файлы: \(mediaTypes.joined(separator: ", ")).", "This is not a recording. Supported files: \(mediaTypes.joined(separator: ", ")).")
            return
        }
        // other people speak in the next recording; the used names stay in the menu
        if phase != .idle { names = [String](repeating: "", count: 20) }
        file = url
        phase = .idle
        measure(url)
    }

    /// The recognizer reads the length, inside its sandbox: the window itself never opens a recording.
    private func measure(_ url: URL) {
        ruler?.terminate()
        length = nil
        let p = Process(), out = Pipe()
        p.executableURL = bundle.appendingPathComponent("transcribe")
        p.arguments = [url.path, "--length"]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.environment = ["HOME": home.path]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { ruler = nil; measuring = false; return }
        ruler = p; measuring = true
        Thread.detachNewThread { [weak self] in
            var data = Data()
            while true { let part = out.fileHandleForReading.availableData; if part.isEmpty { break }; if data.count < 100 { data.append(part.prefix(100)) } }
            p.waitUntilExit()
            let s = p.terminationStatus == 0 ? Double(String(decoding: data, as: UTF8.self).trimmed) : nil
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.ruler === p else { return }   // another recording was chosen meanwhile
                self.ruler = nil; self.measuring = false
                self.length = s.flatMap { $0 > 0 && $0 < 1e6 ? $0 : nil }
            } }
        }
    }

    private var pace: Double? { let p = UserDefaults.standard.double(forKey: "pace"); return p >= 0.3 && p <= 6 ? p : nil }
    var expected: Double? { length.map { promisedTime(length: $0, pace: pace ?? 1) } }
    func left(at now: Double) -> Double? {
        timeLeft(expected: expected, elapsed: now - began, text: textBegan.flatMap { t in progress.map { ($0, now - t) } })
    }

    /// From the decoded sound, not from the length the file claims.
    private func learn(_ json: URL, _ took: Double) {
        Task { [weak self] in
            let n = await Task.detached(priority: .utility) { (try? Transcript.load(json))?.source?.duration }.value
            guard let self, let n, n < 1e6, let p = learnedPace(old: pace, length: n, took: took) else { return }
            UserDefaults.standard.set(p, forKey: "pace")
        }
    }

    func start() {
        guard !busy, let file else { return }
        reload()
        if let p = glossary.problem { phase = .failed(p + L(" Это можно сделать на вкладке «Словарь».", " You can do that in the Dictionary section.")); return }
        cancelNaming()
        proposed = typedNames
        nameNote = nil; progress = nil; status = L("Проверяю файлы программы…", "Checking the program files…"); phase = .running
        began = awake(); textBegan = nil; heardVoices = false
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: L("Расшифровка записи", "Transcribing a recording"))
        launch([file.path, "--speakers", unknownSpeakers ? "auto" : String(speakers)]) { [weak self] code, out, notes in
            guard let self else { return }
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            if phase == .stopped { return }
            guard code == 0 else {
                phase = .failed(notes.last ?? L("Расшифровка не выполнена.", "The transcription failed."))
                return
            }
            // a continued run skips stages and says nothing about the speed
            let took = heardVoices && textBegan != nil ? awake() - began : nil
            completed = (out, notes, took)
            reload()
        }
    }

    private func finish(_ json: URL?) {
        guard let completed else { return }
        self.completed = nil
        guard let json else {
            phase = .failed(L("Расшифровка закончена, но её папка не найдена. Посмотрите в папке Transcripts.", "The transcription is finished, but its folder was not found. Look in the Transcripts folder."))
            return
        }
        phase = .done(json, completed.notes)
        result = json
        if let took = completed.took { learn(json, took) }
        if !proposed.isEmpty { if edit == nil { nameSpeakers(json) } else { waiting = json } }
        NSApp?.requestUserAttention(.informationalRequest)
    }

    /// The recognizer notices within a second that its launcher is gone. Finished stages stay for the next start.
    func stop() {
        guard phase == .running else { return }
        completed = nil
        phase = .stopped
        job?.terminate()
    }

    func quit() { job?.terminate(); ruler?.terminate() }

    private func launch(_ args: [String], done: @escaping @MainActor (Int32, String, [String]) -> Void) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = bundle.appendingPathComponent("transcribe")
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.environment = ["HOME": home.path, "OT_PROGRESS": "1", "OT_LANG": russian ? "ru" : "en"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch {
            done(1, "", [L("Программа установлена не полностью. Переустановите её.", "The program is not fully installed. Install it again.")])
            return
        }
        job = p
        let box = Mailbox()
        var said: [String] = []
        let deliver: @MainActor () -> Void = { [weak self] in
            let (status, notes) = box.take()
            said += notes
            guard let self, let status else { return }
            self.status = status.0; progress = status.1
            if status.1 != nil { if textBegan == nil { textBegan = awake() } } else if status.0.hasPrefix("Спикеры") || status.0.hasPrefix("Speakers") { heardVoices = true }
        }
        let heard: @Sendable (Data) -> Void = { line in
            if box.put(String(decoding: line, as: UTF8.self)) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { deliver() } }
            }
        }
        Thread.detachNewThread { [weak self] in
            var rest = Data()
            while true {
                let chunk = err.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                rest.append(chunk)
                let lines = rest.split(whereSeparator: { $0 == 10 || $0 == 13 })
                let open = rest.last != 10 && rest.last != 13
                for l in open ? lines.dropLast() : lines[...] { heard(l) }
                rest = open ? Data((lines.last ?? Data()).prefix(10_000)) : Data()
                if rest.last == 37 { heard(rest) }   // progress comes as "\rРаспознавание:  12%" without an end of line
            }
            if !rest.isEmpty { heard(rest) }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile().prefix(10_000), as: UTF8.self)
            p.waitUntilExit()
            let code = p.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { deliver(); self?.job = nil; done(code, text.trimmingCharacters(in: .newlines), said) }
            }
        }
    }

    /// The .json in the folder printed by the launcher, which must be one of the listed results.
    nonisolated private static func finished(_ path: String, in results: [URL]) -> URL? {
        guard path.hasPrefix("/"), !path.contains("\n") else { return nil }
        let want = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return results.first { $0.deletingLastPathComponent().resolvingSymlinksInPath().path == want }
    }

    /// The readable text next to the .json, only if it is an ordinary file.
    func textFile(_ json: URL) -> URL? {
        let t = json.deletingPathExtension().appendingPathExtension("txt")
        return (try? t.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true ? t : nil
    }

    func open(_ json: URL) {
        if let t = textFile(json) { NSWorkspace.shared.open(t) }
        else { reload(); error = L("Текстового файла этой расшифровки нет на месте.", "The text file of this transcript is missing.") }
    }
    func reveal(_ json: URL) { NSWorkspace.shared.activateFileViewerSelecting([json.deletingLastPathComponent()]) }

    // MARK: dictionary and hints

    /// Called at start and whenever the window becomes active: the file may have been edited elsewhere.
    func reload() {
        do {
            let g = try terms.read()
            if g.text != glossary.text { glossary = g; findHints() }
        } catch { self.error = error.localizedDescription }
        scan?.cancel()
        scanning = true
        let folder = folder, path = completed?.path
        scan = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let (list, days, finished) = await Self.library(folder, path)
            guard !Task.isCancelled, let self else { return }
            scanning = false
            if list != results { results = list; findNames() }
            if days != recent { recent = days }
            // Read the selection now. It may have changed during the scan.
            if result.map({ !list.contains($0) }) ?? true { result = list.first }
            finish(finished)
        }
    }

    nonisolated private static func library(_ folder: URL, _ path: String?) async -> ([URL], [Recent], URL?) {
        let fm = FileManager.default, keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let dirs = (try? fm.contentsOfDirectory(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let found = dirs.flatMap { dir -> [URL] in
            guard !Task.isCancelled else { return [] }
            return (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        }
            .filter { $0.pathExtension == "json" }
            .compactMap { u -> (URL, Date)? in
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
                return (u, v.contentModificationDate ?? .distantPast)
            }
        guard !Task.isCancelled else { return ([], [], nil) }
        let list = found.sorted { $0.1 > $1.1 }.map(\.0)
        // by the day of the transcription: names and corrections rewrite the files later
        let days = list.map { Recent(json: $0, made: (try? $0.deletingLastPathComponent().resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) }.sorted { $0.made > $1.made }
        return (list, days, path.flatMap { finished($0, in: list) })
    }

    /// Long work runs outside the main thread; the spelling service is asked from here in small portions.
    func findHints() {
        search?.cancel()
        hintsProblem = nil
        guard let result else { hints = []; correctable = 0; searching = false; return }
        searching = true
        let g = glossary, spelling = spellingAvailable()
        search = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let first = await Self.preview(result, g, spelling)
            if Task.isCancelled { return }
            switch first {
            case .failure(let e):
                self?.hints = []; self?.correctable = 0; self?.hintsProblem = e.localizedDescription
            case .success(let (t, places, n)):
                self?.correctable = n
                guard spelling else {
                    self?.hints = []
                    self?.hintsProblem = L("Для подсказок включите проверку правописания на русском языке в настройках клавиатуры macOS. Исправления по словарю доступны и без неё.", "Enable Russian spell checking in macOS Keyboard settings for suggestions. You can still apply your dictionary.")
                    self?.searching = false
                    return
                }
                var unknown: [String: [Int]] = [:]
                let words = places.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(20_000).map(\.key)
                for i in stride(from: 0, to: words.count, by: 100) {
                    let part = Array(words[i..<min(i + 100, words.count)]), plain = knownRussian(part)
                    for w in part where !plain.contains(w) { unknown[w] = places[w] }
                    try? await Task.sleep(for: .milliseconds(1))
                    if Task.isCancelled { return }
                }
                let found = unknown
                let list = await Task.detached(priority: .userInitiated) { grouped(found, in: t.words, glossary: g) }.value
                if Task.isCancelled { return }
                self?.hints = list
            }
            self?.searching = false
        }
    }

    nonisolated private static func preview(_ url: URL, _ glossary: Glossary, _ spelling: Bool) async -> Result<(Transcript, [String: [Int]], Int), Error> {
        Result {
            let t = try Transcript.load(url)
            try Task.checkCancellation()
            return (t, spelling ? unfamiliar(t.words, glossary) : [:], pending(t.words, glossary))
        }
    }

    func add(_ s: Suggestion) {
        edit = Edit(old: nil, term: Term(name: s.guess, variants: [s.word]), hint: s)
    }

    func ignore(_ s: Suggestion) {
        hints.removeAll { $0 == s }
        change { $0.ignore([s.word] + s.seen) }
    }
    func forgetIgnored() { change { $0.forgetIgnored() } }
    func remove(_ t: Term) { change { $0.remove(t) } }
    func removeBroken(_ line: String) { change { $0.removeBroken(line) } }

    /// nil if saved, otherwise what to tell the user.
    func save(_ t: Term, for edit: Edit) -> String? {
        do {
            glossary = try terms.change {
                try $0.put(t, replacing: edit.old)
                if let b = edit.broken { $0.removeBroken(b) }
            }
            fixNote = nil
            if let h = edit.hint { hints.removeAll { $0 == h } }
            findHints()
            return nil
        } catch { return error.localizedDescription }
    }

    private func change(_ f: (inout Glossary) throws -> Void) {
        do { glossary = try terms.change(f); findHints() } catch { self.error = error.localizedDescription }
    }

    // MARK: names

    var typedNames: [String] { unknownSpeakers ? [] : names.prefix(speakers).map(tidyName).filter { !$0.isEmpty } }

    /// Opens «Кто есть кто». The voices are numbered by first appearance, so typed names are only a proposal.
    func nameSpeakers(_ json: URL) {
        cancelNaming()
        loadingSpeakers = true
        loadSpeakers = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let loaded = await Self.speakerInfo(json)
            guard !Task.isCancelled, let self else { return }
            loadingSpeakers = false
            do {
                let (v, lang) = try loaded.get()
                if v.isEmpty { throw Problem(L("В этой расшифровке нет спикеров.", "This transcript has no speakers.")) }
                var left = proposed, names: [Int: String] = [:]
                let fresh = phase.json == json && !v.contains(where: \.isNamed)
                for x in v { names[x.id] = x.isNamed ? x.name : fresh && !left.isEmpty ? left.removeFirst() : "" }
                if edit == nil { naming = Naming(json: json, voices: v, lang: lang, names: names) }
                else { waiting = json }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func cancelNaming() {
        loadSpeakers?.cancel()
        loadingSpeakers = false
        waiting = nil
    }

    nonisolated private static func speakerInfo(_ json: URL) async -> Result<([Voice], String?), Error> {
        Result {
            let t = try Transcript.load(json)
            try Task.checkCancellation()
            return (voices(t), t.lang)
        }
    }

    var confirmSync: (String) -> Bool = { name in
        let alert = NSAlert()
        alert.messageText = L("Изменить «\(name)» в облачной папке?", "Edit “\(name)” in a synced folder?")
        alert.informativeText = L("Расшифровка и резервные копии могут попасть в облако.",
                                  "The transcript and backup files may sync to the cloud.")
        alert.addButton(withTitle: L("Отмена", "Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("Изменить", "Edit"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func edit(_ json: URL, _ options: [String], done: @escaping @MainActor (Int32, String, [String]) -> Void) {
        let args = [json.path] + options
        launch(args) { [weak self] code, out, notes in
            guard code == 5, let self else { done(code, out, notes); return }
            if confirmSync(json.lastPathComponent) {
                launch(args + ["--allow-synced"], done: done)
            } else {
                renaming = false
                fixing = false
            }
        }
    }

    /// An empty field gives the voice its number back.
    func rename(_ n: Naming, _ names: [Int: String]) {
        guard !busy else { return }
        let pairs = n.voices.compactMap { v -> String? in
            let typed = tidyName(names[v.id] ?? ""), new = typed.isEmpty ? speakerLabel(v.id, n.lang) : typed
            return new == v.name ? nil : "\(v.id)=\(new)"
        }
        if pairs.isEmpty { return }
        renaming = true; nameNote = nil
        edit(n.json, ["--rename", pairs.joined(separator: ",")]) { [weak self] code, _, notes in
            guard let self else { return }
            renaming = false
            if code == 0 { nameNote = Note(json: n.json, text: ([L("Имена подписаны.", "Names applied.")] + notes).joined(separator: "\n")) }
            else { self.error = ([L("Не удалось подписать имена.", "Could not apply the names.")] + notes).joined(separator: "\n") }
            findNames()
        }
    }

    /// Names already used in the last transcripts.
    func findNames() {
        let list = Array(results.prefix(20))
        loadNames?.cancel()
        loadNames = Task(priority: .utility) { [weak self] in
            let found = await Self.previousNames(list)
            guard !Task.isCancelled else { return }
            self?.usedNames = found
        }
    }

    nonisolated private static func previousNames(_ list: [URL]) async -> [String] {
        var out: [String] = []
        for u in list {
            if Task.isCancelled { break }
            guard let t = try? Transcript.load(u) else { continue }
            for v in voices(t) where v.isNamed && !out.contains(tidyName(v.name)) { out.append(tidyName(v.name)) }
            if out.count >= 15 { break }
        }
        return Array(out.prefix(15))
    }

    /// Applies the dictionary to the chosen transcript without recognizing it again.
    func fixTranscript() {
        guard !busy, let target = result else { return }
        cancelNaming()
        if nameNote?.json == target { nameNote = nil }
        fixing = true; fixNote = nil
        edit(target, ["--update-terms"]) { [weak self] code, _, notes in
            guard let self else { return }
            fixing = false
            if code != 0 {
                let name = target.deletingLastPathComponent().lastPathComponent
                let message = L("Не удалось исправить расшифровку «\(name)».", "Could not correct the transcript “\(name)”.")
                self.error = ([message] + notes).joined(separator: "\n")
            }
            guard result == target else { return }
            if code == 0 { fixNote = notes.isEmpty ? L("Готово.", "Done.") : notes.joined(separator: "\n") }
            findHints()
        }
    }
}
