// Tests of the window's logic, its views and its work with the real recognizer. Synthetic data only, unless a recording is given.
// Build: swiftc -O -swift-version 5 -o T tests/app_test.swift app/{Language,Estimate,About,Core,Spelling,Model,Views}.swift -parse-as-library
// Run:   T TERMS_TXT SCRATCH_DIR [DEV_TREE RECORDING]   (about 90 s with two voices that take turns)
import AppKit
import Combine
import SwiftUI

@MainActor var failed = 0
@MainActor func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { failed += 1 } }
@MainActor func wait(_ seconds: Double, until f: () -> Bool) -> Bool {
    let end = Date() + seconds
    while !f() && Date() < end { RunLoop.main.run(until: Date() + 0.05) }
    return f()
}
@MainActor func picture(_ m: Model, _ path: String, dark: Bool = false) {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let v = NSHostingView(rootView: MainView(m: m).background(Color(nsColor: .windowBackgroundColor)))
    w.contentView = v
    w.setFrameOrigin(NSPoint(x: -6000, y: -6000)); w.orderFrontRegardless()
    _ = wait(1) { false }
    func save(_ v: NSView, _ p: String) {
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p))
    }
    save(v, path)
    if let s = w.attachedSheet?.contentView { save(s, path.replacingOccurrences(of: ".png", with: "-sheet.png")) }
    w.orderOut(nil)
}

@main struct Tests {
    // Set PROFILE_LIBRARY=1 for a synthetic latency probe. Time only work that blocks the caller.
    @MainActor static func profile(_ root: URL) throws {
        let home = root.appendingPathComponent("profile"), fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent("Transcripts"), withIntermediateDirectories: true)
        try Data().write(to: home.appendingPathComponent("Transcripts/terms.txt"))
        let model = Model(bundle: root, home: home)
        _ = wait(5) { !model.scanning }
        for i in 0..<1000 {
            let folder = model.folder.appendingPathComponent("meeting-\(i)")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"version":1,"words":[]}"#.utf8).write(to: folder.appendingPathComponent("meeting.json"))
        }
        let large = root.appendingPathComponent("large.json")
        let word = #"{"w":"привет","s":0.0,"e":0.2,"sp":1}"#
        let json = #"{"version":1,"speakers":{"1":"Speaker 1"},"words":["# + String(repeating: word + ",", count: 250_000) + word + "]}"
        try Data(json.utf8).write(to: large)
        let before = awake()
        model.reload()
        let scan = awake() - before
        check("all results loaded", wait(30) { model.results.count == 1000 })
        var pulse = false
        let start = awake()
        model.nameSpeakers(large)
        let load = awake() - start
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { pulse = model.loadingSpeakers }
        check("names ready", wait(30) { model.naming?.json == large })
        check("main thread can respond while reading names", pulse)
        print("1000 folders, \(json.utf8.count) bytes. Synchronous reload \(scan * 1000) ms, nameSpeakers \(load * 1000) ms")
    }

    @MainActor static func checkTimes(_ root: URL) throws {
        let file = root.appendingPathComponent("times.json")
        let nested = #"{"version":1,"words":[{"w":"API","orig":"апиай","orig_words":[{"w":"апиай","s":0,"e":1e20}],"s":0,"e":1}]}"#
        try Data(nested.utf8).write(to: file)
        check("invalid original interval rejected", (try? Transcript.load(file)) == nil)
        for (start, end, valid) in [(0.0, 0.0, true), (3.4, 4.1, true), (-1, 0, false), (2, 1, false), (1e20, 1e20, false)] {
            let json = #"{"version":1,"words":[{"w":"API","orig":"апиай","s":\#(start),"e":\#(end)}]}"#
            try Data(json.utf8).write(to: file)
            do {
                _ = try Transcript.load(file)
                check("legacy interval \(start)–\(end)", valid)
            } catch {
                check("invalid interval \(start)–\(end)", !valid && error.localizedDescription.contains("врем"))
            }
        }
    }

    @MainActor static func checkCorrections(_ root: URL) throws {
        let fm = FileManager.default, bundle = root.appendingPathComponent("mock"), home = bundle.appendingPathComponent("home")
        let dir = home.appendingPathComponent("Transcripts/meeting")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try "API = апиай\n".write(to: bundle.appendingPathComponent("terms.default.txt"), atomically: true, encoding: .utf8)
        let launcher = bundle.appendingPathComponent("transcribe")
        let script = """
        #!/bin/sh
        if [ "$2" = "--speakers" ]; then
            /bin/mkdir "$HOME/Transcripts/new" || exit 1
            /bin/cp "$HOME/Transcripts/meeting/meeting.json" "$HOME/Transcripts/new/new.json" || exit 1
            echo "$HOME/Transcripts/new"
            exit 0
        fi
        if [ -f "$HOME/cloud" ]; then
            case "$*" in *" --allow-synced") echo confirmed >&2; exit 0 ;; *) exit 5 ;; esac
        fi
        if [ "$2" = "--rename" ]; then exit 0; fi
        if [ ! -f "$HOME/retry" ]; then echo "Write failed" >&2; exit 1; fi
        /bin/mv "$HOME/retry" "$1" || exit 1
        echo "Updated" >&2
        """
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        let doc = #"{"version":1,"speakers":{"1":"Speaker 1"},"words":[{"w":"апиай","s":0,"e":0.2,"sp":1}]}"#
        try Data(doc.utf8).write(to: dir.appendingPathComponent("meeting.json"))
        let model = Model(bundle: bundle, home: home, spellingAvailable: { false })
        model.tab = .hints
        check("manual corrections available without spelling", wait(5) { model.correctable == 1 && !model.searching } && model.hintsProblem?.contains("правописания") == true)
        guard let file = model.result else { return }
        picture(model, root.deletingLastPathComponent().appendingPathComponent("shot-no-spelling.png").path)
        model.nameSpeakers(file)
        if wait(5, until: { model.naming != nil }), let sheet = model.naming {
            model.naming = nil
            model.rename(sheet, [1: "Анна"])
        }
        check("rename note present before failure", wait(5) { model.nameNote != nil })
        model.fixTranscript()
        check("failed correction identifies transcript despite pending changes", wait(5) { !model.fixing && !model.searching } && model.correctable == 1 && model.error?.contains("meeting") == true && model.error?.contains("Write failed") == true)
        model.error = nil
        let updated = doc.replacingOccurrences(of: #""w":"апиай""#, with: #""w":"API","orig":"апиай""#)
        try Data(updated.utf8).write(to: home.appendingPathComponent("retry"))
        model.fixTranscript()
        check("retry clears stale notices", wait(5) { !model.fixing && !model.searching } && model.correctable == 0 && model.nameNote == nil && model.error == nil && model.fixNote == "Updated")
        let cloud = home.appendingPathComponent("cloud")
        try Data().write(to: cloud)
        var prompts = [String]()
        model.confirmSync = { prompts.append($0); return prompts.count > 1 }
        model.fixTranscript()
        check("cancel synced edit", wait(5) { !model.busy && !model.fixing } && prompts == ["meeting.json"] && model.fixNote == nil && model.error == nil)
        model.fixTranscript()
        check("confirm synced correction", wait(5) { !model.fixing } && model.fixNote == "confirmed")
        model.nameSpeakers(file)
        if wait(5, until: { model.naming != nil }), let sheet = model.naming {
            model.naming = nil
            model.rename(sheet, [1: "Анна"])
        }
        check("confirm synced rename separately", wait(5) { !model.renaming } && prompts.count == 3 && model.nameNote?.text.contains("confirmed") == true)
        try fm.removeItem(at: cloud)
        let other = file.deletingLastPathComponent().appendingPathComponent("other.json")
        try Data(doc.utf8).write(to: other)
        model.reload()
        model.result = other
        model.nameSpeakers(other)
        model.result = file
        model.nameSpeakers(file)
        model.result = other
        check("latest selection wins during refresh", wait(5) { !model.scanning && !model.searching && !model.loadingSpeakers } && model.result == other && model.correctable == 1 && model.naming == nil && model.fixNote == nil)
        model.nameSpeakers(file)
        model.nameSpeakers(other)
        check("only the last naming sheet opens", wait(5) { !model.loadingSpeakers } && model.naming?.json == other)
        model.naming = nil
        model.file = home.appendingPathComponent("new.wav")
        model.names[0] = "Анна"
        model.start()
        check("new transcription selected after background scan", wait(5) { !model.busy && !model.loadingSpeakers } &&
              model.result?.lastPathComponent == "new.json" && model.phase.json == model.result && model.naming?.names[1] == "Анна")
    }

    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let a = CommandLine.arguments, fm = FileManager.default
        // without Roadmap: the tests need a few common terms that the dictionary does not know yet
        let source = try String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).filter { a.last == "--forms" || !$0.hasPrefix("Roadmap") }.joined(separator: "\n")
        var g = Glossary(text: source)
        if a.count > 2, a[2] == "--forms" {   // compared with ot/terms.py
            print(replacements(g.terms).map { "\($0)\t\($1)" }.sorted().joined(separator: "\n"))
            return
        }
        isRussian = true
        NSApplication.shared.setActivationPolicy(.accessory)
        let known: ([String]) -> Set<String> = knownRussian

        // dictionary file
        check("file unchanged by reading", g.text == source)
        check("no problems in the shipped dictionary", g.problem == nil && g.terms.count == 34)
        try g.put(Term(name: "Datadog", variants: ["датадог"]))
        check("term added, comments kept", g.terms.count == 35 && g.text.contains("# Аббревиатуры") && g.text.contains("\nDatadog = датадог\n"))
        check("ignore line stays last", g.lines.last!.hasPrefix(Glossary.ignorePrefix))
        try g.put(Term(name: "datadog", variants: ["дата дог", "Датадог"]))
        check("second variant joins the same term", g.terms.filter { $0.name.lowercased() == "datadog" }.map(\.variants) == [["датадог", "дата дог"]])
        let old = g.terms.first { $0.name == "Google" }!
        try g.put(Term(name: "Google", variants: ["гугл", "гугол"]), replacing: old)
        check("term edited in place", g.lines.firstIndex { $0.hasPrefix("Google =") } == Glossary(text: source).lines.firstIndex { $0.hasPrefix("Google =") })
        g.remove(g.terms.first { $0.name == "Google" }!)
        check("term removed", !g.text.contains("Google"))
        try g.put(Term(name: "C#", variants: ["си шарп"]))
        check("C# allowed", g.terms.contains { $0.name == "C#" })
        for bad in [Term(name: "A=B", variants: ["аб"]), Term(name: "", variants: ["аб"]), Term(name: "X", variants: []), Term(name: "# X", variants: ["икс"]),
                    Term(name: "*X", variants: ["икс"]), Term(name: "X\nY = z", variants: ["икс"]), Term(name: "X", variants: ["икс # y"])] {
            let before = g.text
            check("refused: \(bad.line.debugDescription)", (try? g.put(bad)) == nil && g.text == before)
        }
        check("typo reported with its line", Glossary(text: "A = а\nоопс\n").problem?.contains("строке 2") == true)
        var broken = Glossary(text: "A = а\nоопс\n"); try broken.put(Term(name: "B", variants: ["бэ"]))
        check("broken line kept", broken.text == "A = а\nоопс\nB = бэ\n")
        check("trailing note kept", { var x = Glossary(text: "C# = си шарп # note\n"); try? x.put(Term(name: "C#", variants: ["сишарп"], note: x.terms[0].note), replacing: x.terms[0]); return x.text == "C# = сишарп # note\n" }())

        check("broken line can be removed", { var x = Glossary(text: "A = а\nоопс\n"); x.removeBroken("оопс"); return x.text == "A = а\n" && x.problem == nil }())
        check("joining keeps the russified mark", { var x = Glossary(text: "*Excel = эксель\n"); try? x.put(Term(name: "excel", variants: ["иксель"])); return x.text == "*Excel = эксель, иксель\n" }())
        check("one of two equal names edited in place", { var x = Glossary(text: "G = гугл # a\nG = гугель # b\n"); var t = x.terms[0]; let o = t; t.variants = ["гугол"]; try? x.put(t, replacing: o); return x.text == "G = гугол # a\nG = гугель # b\n" }())
        check("useless variants refused", ["c#", ".нет", "дата дог!"].allSatisfy { v in var x = Glossary(text: ""); return (try? x.put(Term(name: "X", variants: [v]))) == nil })
        check("spaces and letters tidied", { var x = Glossary(text: ""); try? x.put(Term(name: " X ", variants: ["дата  дог", "ге\u{0438}\u{0306}т"])); return x.text == "X = дата дог, гейт\n" }())
        check("line separator cannot split a term", { var x = Glossary(text: ""); try? x.put(Term(name: "X\u{2028}Y", variants: ["икс"])); return x.text == "X Y = икс\n" }())
        check("invisible characters ignored", Glossary(text: "\u{FEFF}A = а\n\u{200B}\n").problem == nil)

        // warnings
        check("ordinary word warned", !g.warnings(for: Term(name: "Table", variants: ["стол"]), replacing: nil, known: known).isEmpty)
        check("no warning for a real term", g.warnings(for: Term(name: "Bedrock", variants: ["бэдрок"]), replacing: nil, known: known).isEmpty)
        check("no warning for Latin variants", g.warnings(for: Term(name: "Kubernetes2", variants: ["kubernetes two", "s3"]), replacing: nil, known: known).isEmpty)
        check("clash warned", g.warnings(for: Term(name: "Foo", variants: ["апиай"]), replacing: nil, known: known).contains { $0.contains("API") })

        // suggestions
        let text = "Мы смотрели датадог вчера. Потом в датадоге, через датадогом и снова созвонились с Анной про апиай, за гейтвеем, эксельку и роудмапа обычный какой-то стол по-моему кое-что"
        let words = text.split(separator: " ").map { Transcript.Word(w: String($0), orig: nil) } + [Transcript.Word(w: "API", orig: "апиай")]
        let original = try JSONDecoder().decode(Transcript.Word.self, from: Data(#"{"w":"Old","orig":"гит хаб","orig_words":[{"w":"гит","s":0,"e":0.2},{"w":"хаб","s":0.8,"e":1}],"s":0,"e":1}"#.utf8))
        check("original word times used for dictionary preview", pending([original, .init(w: "Other", orig: "тест", s: 0.8, e: 1)], Glossary(text: "New = хаб\n")) == 2)
        let fresh = Glossary(text: source), s = suggestions(in: words, glossary: fresh, known: known)
        check("forms joined, known words skipped: \(s.map(\.word))", s.map(\.word) == ["датадог", "роудмап"])
        check("count and spelling", s.first?.count == 3 && s.first?.guess == "Datadog")
        let one = { (t: String) in suggestions(in: t.split(separator: " ").map { .init(w: String($0)) }, glossary: fresh, known: known).map(\.word) }
        check("base form guessed: \(one("датадога датадогу датадоге воркшопа воркшопы"))", Set(one("датадога датадогу датадоге воркшопа воркшопы")) == ["датадог", "воркшоп"])
        let many = (0..<20_000).map { i in Transcript.Word(w: String((0..<9).map { k in Array("бвгджзклмнпрст")[(i >> k) % 14] }) + "ов") }, t0 = Date()
        _ = suggestions(in: many, glossary: fresh, known: { _ in [] })
        check("hostile transcript handled in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s", Date().timeIntervalSince(t0) < 5)
        var ign = fresh; ign.ignore(["датадог"])
        check("ignored with its forms", !suggestions(in: words, glossary: ign, known: known).contains { $0.word.hasPrefix("датадог") })
        check("guesses", ["антропик": "Anthropic", "бэдрок": "Bedrock", "кастомер": "customer", "графана": "Grafana", "гугль": "Google", "оунер": "owner"].allSatisfy { latinGuess($0, extra: fresh.terms.map(\.name)) == $1 })
        let py = try String(contentsOf: URL(fileURLWithPath: a[1]).deletingLastPathComponent().appendingPathComponent("ot/media.py"), encoding: .utf8).split(separator: "\n").first { $0.hasPrefix("EXT") }!
        check("same formats as the recognizer", Set(py.matches(of: #/"\.(\w+)"/#).map { String($0.1) }) == Set(mediaTypes))
        check("no wild guess", latinGuess("фыркалка") == "" && latinGuess("мурзилка") == "")

        // voices and names
        let talk = Transcript(version: 1, words: "да привет я расскажу про датадог и наши планы".split(separator: " ").enumerated().map { .init(w: String($1), sp: $0 == 0 ? 2 : 1) } + [.init(w: "ага", sp: 2), .init(w: "шум", sp: 0)],
                              speakers: ["1": "Анна", "2": "Спикер 2", "0": "Неизвестно"])
        let vs = voices(talk)
        check("voices with quotes, without the unknown one", vs.map(\.id) == [1, 2] && vs[0].isNamed && !vs[1].isNamed && vs[0].quotes == ["привет я расскажу про датадог и наши планы"] && vs[1].quotes == ["да", "ага"])
        let odd = voices(Transcript(version: 1, words: [], speakers: ["1": String(repeating: "я", count: 1_000_000), "01": "Б", "+1": "В", "-2": "Г", "0": "Д"]))
        check("odd speaker keys ignored, long name cut", odd.map(\.id) == [1] && odd[0].name.count == 80)
        check("thousands of speakers cut", voices(Transcript(version: 1, words: [], speakers: Dictionary(uniqueKeysWithValues: (1...80_000).map { (String($0), "Имя \($0)") }))).map(\.id) == Array(1...50))
        check("labels in both languages are not names", voices(Transcript(version: 1, words: [], speakers: ["1": "Speaker 1", "2": "Спикер 2"])).allSatisfy { !$0.isNamed })
        isRussian = false
        check("English messages", Glossary(text: "оопс\n").problem == "Line 1 of the dictionary: there is no “=” sign. Transcription will not start until the line is corrected or deleted.")
        isRussian = true
        check("name made safe", tidyName("  Анна,\nБорисовна = я ") == "Анна Борисовна = я")

        check("window in Applications finds the program, a whole folder uses itself", programFolder(of: URL(fileURLWithPath: "/Applications/GigaTranscribe.app")).path == "/Library/Application Support/GigaTranscribe" && (a.count < 4 || programFolder(of: URL(fileURLWithPath: a[3] + "/GigaTranscribe.app")).lastPathComponent == URL(fileURLWithPath: a[3]).lastPathComponent))
        // time estimate
        check("estimate fits the measured runs", abs(expectedTime(length: 600, pace: 1) - 74) < 6 && abs(expectedTime(length: 8880, pace: 1) - 636) < 10)
        check("the promise is on the safe side", promisedTime(length: 600, pace: 1) > 89 && promisedTime(length: 8880, pace: 1) > 636 * 1.3)
        let near = { (a: Double?, b: Double) in a.map { abs($0 - b) < 0.01 } == true }
        check("slow run counts at once, fast one by a quarter", near(learnedPace(old: nil, length: 600, took: 141.6), 2) && near(learnedPace(old: 1, length: 600, took: 141.6), 2) && near(learnedPace(old: 2, length: 600, took: 70.8), 1.75))
        check("first fast run does not make it bold; short runs and nonsense", near(learnedPace(old: nil, length: 600, took: 40), 1) && learnedPace(old: nil, length: 90, took: 50) == nil && learnedPace(old: nil, length: 600, took: 1e9) == 6)
        check("time left", timeLeft(expected: 100, elapsed: 40, text: nil) == 60 && timeLeft(expected: 100, elapsed: 140, text: nil) == nil && timeLeft(expected: nil, elapsed: 5, text: nil) == nil && near(timeLeft(expected: 100, elapsed: 90, text: (0.25, 10)), 36))
        check("time in words, rounded up", [20, 55, 70, 630, 3600, 4210].map { roughly($0) } == ["меньше минуты", "около минуты", "около 2 мин", "около 11 мин", "около 1 ч", "около 1 ч 11 мин"] && clock(2530) == "42:10" && clock(8880) == "2:28:00")

        // model with its own home folder
        let root = URL(fileURLWithPath: a[2]).absoluteURL.resolvingSymlinksInPath().appendingPathComponent("app-\(UUID().uuidString)"), home = root.appendingPathComponent("home")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let tree = a.count > 4 ? URL(fileURLWithPath: a[3]) : root
        if a.count <= 4 { try source.write(to: root.appendingPathComponent("terms.default.txt"), atomically: true, encoding: .utf8) }
        try checkTimes(root)
        if ProcessInfo.processInfo.environment["PROFILE_LIBRARY"] == "1" {
            try profile(root)
            if failed > 0 { throw Problem("Profile checks failed") }
            return
        }
        try checkCorrections(root)
        let m = Model(bundle: tree, home: home), file = home.appendingPathComponent("Transcripts/terms.txt")
        check("dictionary created on first start, private", (try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600 && m.error == nil)
        try source.write(to: file, atomically: true, encoding: .utf8); m.reload()
        picture(m, a[2] + "/shot-empty.png")
        let dir = home.appendingPathComponent("Transcripts/встреча"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let doc: [String: Any] = ["version": 1, "source": ["name": "встреча.mkv", "duration": 60], "speakers": ["1": "Спикер 1"], "warnings": [], "segments": [[0, 60, 1]],
                                  "words": (text + " " + text + " бэдрок и бэдроком, кастомер и кастомеры").split(separator: " ").enumerated().map { ["w": String($1), "s": Double($0) / 2, "e": Double($0) / 2 + 0.4, "p": -0.1, "sp": 1] as [String: Any] }]
        try JSONSerialization.data(withJSONObject: doc).write(to: dir.appendingPathComponent("встреча.json"))
        let settled = { _ = wait(20) { !m.scanning && !m.searching } }
        m.reload(); settled()
        check("finished transcript found, hints shown", m.result != nil && m.hints.contains { $0.word == "бэдрок" })
        check("listed among the finished ones", m.recent.map(\.name) == ["встреча"] && m.recent[0].made.timeIntervalSinceNow > -60)
        m.look = .dark; check("dark theme chosen and remembered", NSApp.appearance?.name == .darkAqua && UserDefaults.standard.string(forKey: "look") == "dark"); m.look = .system; check("follows macOS again", NSApp.appearance == nil)
        m.tab = .hints; picture(m, a[2] + "/shot-hints.png"); picture(m, a[2] + "/shot-hints-dark.png", dark: true)
        m.add(m.hints.first { $0.word == "датадог" }!); picture(m, a[2] + "/shot-editor.png")
        let outside = try String(contentsOf: file, encoding: .utf8) + "Foo = фууу\n"; try outside.write(to: file, atomically: true, encoding: .utf8)
        check("saved", m.save(m.edit!.term, for: m.edit!) == nil); settled()
        check("places to correct: \(m.correctable)", m.correctable == 8)   // Datadog 3 and API 1, the text is there twice
        m.edit = nil
        check("edit made elsewhere survives", try String(contentsOf: file, encoding: .utf8).contains("Foo = фууу") && m.glossary.terms.contains { $0.name == "Datadog" })
        check("hints refreshed: \(m.hints.map(\.word))", m.hints.contains { $0.word == "кастомер" })
        if let h = m.hints.first(where: { $0.word == "кастомер" }) { m.ignore(h) }; settled()
        check("ignored word gone, file still valid", !m.hints.contains { $0.word == "кастомер" } && m.glossary.problem == nil)
        m.tab = .dictionary; picture(m, a[2] + "/shot-dictionary.png")
        let two = Transcript(version: 1, words: [(1, "Привет, я посмотрел твой план, давай начнём со сроков и потом обсудим бюджет на весну"), (2, "Хорошо, у меня как раз готовы цифры по серверам, могу сразу показать таблицу"),
                                                 (1, "Отлично, тогда показывай, а я пока запишу вопросы для следующей встречи")].flatMap { sp, t in t.split(separator: " ").map { .init(w: String($0), sp: sp) } },
                             speakers: ["1": "Спикер 1", "2": "Спикер 2"])
        m.tab = .run; m.names[0] = "Анна"; m.names[1] = "Борис"
        m.naming = .init(json: m.result!, voices: voices(two), lang: nil, names: [1: "Анна", 2: "Борис"]); picture(m, a[2] + "/shot-names.png")
        m.naming = nil; isRussian = false; for t in [Model.Tab.run, .transcripts, .hints, .dictionary, .about] { m.tab = t; picture(m, a[2] + "/shot-en-\(t).png") }; isRussian = true; m.tab = .run; m.names = [String](repeating: "", count: 20); _ = wait(0.5) { false }

        if a.count > 4 {
            func fix() { m.fixTranscript(); _ = wait(60) { !m.fixing }; settled() }
            fix()
            check("transcript corrected without recognition: \(m.fixNote ?? "")", m.fixNote == "Исправлено терминов: 8." && m.correctable == 0)
            let txt = try Transcript.load(m.result!).words.map(\.w).joined(separator: " ")
            check("new text", txt.contains("Datadog вчера.") && txt.contains("в Datadog'е,") && !txt.contains("датадог"))
            // a mistake in the dictionary can be corrected in the finished text
            let dd = m.glossary.terms.first { $0.name == "Datadog" }!
            check("term renamed", m.save(Term(name: "Datadoc", variants: dd.variants), for: .init(old: dd, term: dd)) == nil); settled()
            check("six places wait", m.correctable == 6); fix()
            m.remove(m.glossary.terms.first { $0.name == "Datadoc" }!); settled(); fix()
            check("deleted term gives the heard words back", try Transcript.load(m.result!).words.map(\.w).joined(separator: " ").contains("в датадоге, через датадогом"))
            let txtFile = dir.appendingPathComponent("встреча.txt"); try "мои правки".write(to: txtFile, atomically: true, encoding: .utf8)
            _ = m.save(dd, for: .init(old: nil, term: dd)); settled(); fix()
            check("hand-edited text kept", try String(contentsOf: dir.appendingPathComponent("встреча (ваши правки).txt"), encoding: .utf8) == "мои правки" && String(contentsOf: txtFile, encoding: .utf8).contains("Datadog"))

            m.choose(dir); check("folder refused", m.file == nil && m.error != nil); m.error = nil
            let rec = home.appendingPathComponent("моя запись.wav"); try fm.copyItem(atPath: a[4], toPath: rec.path)
            let broken = home.appendingPathComponent("плохая.wav"); try "это не звук".write(to: broken, atomically: true, encoding: .utf8)
            m.choose(broken); check("length is being read", m.measuring); check("no estimate for a damaged file, no error either", wait(40) { !m.measuring } && m.length == nil && m.expected == nil && m.error == nil)
            m.choose(broken); m.choose(rec)   // the first answer comes too late and must not count
            check("length read in the sandbox: \(m.length ?? 0)", wait(40) { !m.measuring } && abs((m.length ?? 0) - 90) < 1 && m.expected != nil)
            m.tab = .run; m.choose(rec); m.names[0] = " Анна"; m.names[1] = "Борис, Ив"; m.start()
            check("started", m.phase == .running && m.busy)
            check("reaches speakers", wait(60) { m.status.hasPrefix("Спикеры") }); check("time left is shown", wait(20) { m.length != nil } && m.left(at: awake()) != nil); picture(m, a[2] + "/shot-running.png")
            m.stop()
            var told = 0; let watch = m.objectWillChange.sink { told += m.phase == .stopped ? 1 : 0 }
            check("stopped", wait(15) { !m.busy } && m.phase == .stopped)
            check("window told that it is free again", told > 0); watch.cancel()
            picture(m, a[2] + "/shot-stopped.png"); _ = wait(0.3) { false }
            let ps = Process(), o = Pipe(); ps.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); ps.arguments = ["-f", tree.path + "/python"]; ps.standardOutput = o; try ps.run(); ps.waitUntilExit()
            check("no process left after stop", o.fileHandleForReading.readDataToEndOfFile().isEmpty)
            var seen: [Double] = []
            m.edit = .init(old: nil, term: Term(name: "", variants: []))   // the user is adding a term when the run ends
            m.start(); _ = wait(240) { if let p = m.progress, p != seen.last { seen.append(p) }; return !m.busy }
            check("finished", { if case .done = m.phase { return true }; return false }())
            check("progress was shown and grew", seen.count > 1 && seen == seen.sorted())
            check("no speed learned from a short recording", UserDefaults.standard.double(forKey: "pace") == 0); check("newest first among the finished ones", m.recent.first?.name == "моя запись" && m.recent.count == 2)
            check("its result is selected", m.result?.lastPathComponent == "моя запись.json" && m.textFile(m.result!) != nil); settled()
            check("names wait while a term is being edited", m.naming == nil && m.edit != nil)
            m.edit = nil; _ = wait(5) { m.naming != nil }
            check("asked who is who, typed names proposed: \(m.naming?.names ?? [:])", m.naming?.names == [1: "Анна", 2: "Борис Ив"])
            if let n = m.naming { m.naming = nil; m.rename(n, [1: "Борис, Ив", 2: "Анна = я"]); check("renaming started", m.renaming); _ = wait(60) { !m.busy } }
            check("names written: \(m.nameNote?.text ?? "")", try Transcript.load(m.result!).speakers == ["1": "Борис Ив", "2": "Анна = я"] && m.nameNote == .init(json: m.result!, text: "Имена подписаны.")
                  && String(contentsOf: m.textFile(m.result!)!, encoding: .utf8).contains("Борис Ив:"))
            check("used names offered later", wait(10) { m.usedNames == ["Борис Ив", "Анна = я"] })
            m.nameSpeakers(m.result!); _ = wait(5) { !m.loadingSpeakers }; check("given names are kept when opened again", m.naming?.names == [1: "Борис Ив", 2: "Анна = я"])
            if let n = m.naming { m.naming = nil; m.rename(n, [1: "", 2: "Анна = я"]); _ = wait(60) { !m.busy } }
            check("empty field gives the number back", try Transcript.load(m.result!).speakers == ["1": "Спикер 1", "2": "Анна = я"])
            picture(m, a[2] + "/shot-done.png")
            let other = m.results.first { $0 != m.result }!   // another transcript, damaged meanwhile
            m.nameSpeakers(other); _ = wait(5) { !m.loadingSpeakers }; if let n = m.naming { m.naming = nil; try "{}".write(to: other, atomically: true, encoding: .utf8); m.rename(n, [1: "Вера"]); _ = wait(60) { !m.busy } }
            check("failed renaming is reported: \(m.error ?? "")", m.error?.hasPrefix("Не удалось подписать имена.\nЭто не файл") == true && m.nameNote?.json != other); m.error = nil
            m.choose(rec); check("names do not pass to the next recording", m.typedNames.isEmpty && m.usedNames.contains("Анна = я"))
            try fm.removeItem(at: rec); m.start(); _ = wait(60) { !m.busy }
            check("missing file explained: \(m.phase)", m.phase == .failed("Файл не найден."))
        }
        print(failed == 0 ? "all passed" : "FAILED \(failed)")
        if failed > 0 { exit(1) }
    }
}
