// Dictionary file and suggestions. No interface here, so that tests can use it.
// Parsing and endings must match ot/terms.py: tests/app_test.swift compares the two.
import Foundation

struct Term: Equatable, Identifiable {
    var name: String
    var variants: [String]
    var soft = false          // russified word: only the base form becomes Latin
    var note = ""             // trailing comment of the line
    var id: String { line }

    var line: String { "\(soft ? "*" : "")\(name) = \(variants.joined(separator: ", "))\(note)" }

    /// nil for an empty line or a comment.
    static func parse(_ line: String) throws -> Term? {
        let raw = line.filter { $0 != "\u{200B}" && $0 != "\u{FEFF}" }
        let cut = raw.range(of: #"(^|\s)#(\s.*|$)"#, options: .regularExpression)
        let body = (cut.map { String(raw[..<$0.lowerBound]) } ?? raw).trimmed
        if body.isEmpty { return nil }
        guard let eq = body.firstIndex(of: "=") else { throw Problem(L("нет знака «=»", "there is no “=” sign")) }
        let left = body[..<eq].trimmed
        let name = String(left.drop { $0 == "*" || $0 == " " })
        if name.isEmpty { throw Problem(L("нет термина перед «=»", "there is no term before “=”")) }
        let variants = body[body.index(after: eq)...].split(separator: ",").map(\.trimmed).filter { !$0.isEmpty }
        return Term(name: name, variants: variants, soft: left.hasPrefix("*"), note: cut.map { String(raw[$0]) } ?? "")
    }

    /// Everything the program will replace for this term.
    var forms: [String] {
        variants.map(normal).flatMap { v in soft ? [v] : [v] + inflected(v) }
    }
}

struct Problem: Error, LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

func normal(_ s: String) -> String {
    s.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
func isCyrillic(_ s: String) -> Bool { !s.isEmpty && s.unicodeScalars.allSatisfy { (0x430...0x44F).contains($0.value) || $0.value == 0x451 } }

private let hard = ["а", "у", "ом", "е", "ов", "ам", "ами", "ах"]
private let yot = ["я", "ю", "ем", "е", "и", "ев", "ям", "ями", "ях"]
private let softSign = ["я", "ю", "ем", "е", "и", "ей", "ям", "ями", "ях"]
private let fem = ["ы", "е", "у", "ой"]

func inflected(_ v: String) -> [String] {
    guard let last = v.last, ("а"..."я").contains(last) else { return [] }
    let stem = String(v.dropLast())
    switch last {
    case "й": return yot.map { stem + $0 }
    case "ь": return softSign.map { stem + $0 }
    case "а": return fem.map { stem + $0 }
    case "е", "и", "о", "у", "ы", "э", "ю", "я": return []
    case "г": return hard.map { v + $0 }
    case "к", "х", "ж", "ш", "ч", "щ": return (hard + ["и"]).map { v + $0 }
    default: return (hard + ["ы"]).map { v + $0 }
    }
}

/// For grouping only: also the plural of «экселька», which the recognizer's rules leave out.
private func allForms(_ v: String) -> [String] {
    inflected(v) + (["ка", "га", "ха"].contains { v.hasSuffix($0) } ? [v.dropLast() + "и"] : [])
}

/// Words that could be the base form of `w`.
private func bases(_ w: String) -> [String] {
    var out = [w]
    for e in Set(hard + yot + softSign + fem + ["и", "ы"]) where w.hasSuffix(e) {
        let stem = String(w.dropLast(e.count))
        for b in [stem, stem + "й", stem + "ь", stem + "а"] where b.count >= 3 && !b.hasSuffix("ьк") && allForms(b).contains(w) { out.append(b) }
    }
    return out
}

/// terms.txt: keeps comments, order and lines it does not understand.
struct Glossary {
    static let ignorePrefix = "# Не предлагать: "
    private(set) var lines: [String]

    init(text: String) {
        lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        while lines.last == "" { lines.removeLast() }
    }

    var text: String { lines.joined(separator: "\n") + "\n" }
    var terms: [Term] { lines.compactMap { try? Term.parse($0) } }
    /// First line the recognizer would stop at.
    var broken: (text: String, problem: String)? {
        for (i, l) in lines.enumerated() {
            do { _ = try Term.parse(l) } catch { return (l, L("В строке \(i + 1) словаря \(error.localizedDescription). Расшифровка не начнётся, пока строка не исправлена.", "Line \(i + 1) of the dictionary: \(error.localizedDescription). Transcription will not start until the line is corrected or deleted.")) }
        }
        return nil
    }
    var problem: String? { broken?.problem }
    mutating func removeBroken(_ text: String) {
        if let i = lines.firstIndex(of: text), (try? Term.parse(text)) == nil { lines.remove(at: i) }
    }
    /// The term a new one would join.
    func existing(_ name: String, except old: Term? = nil) -> Term? {
        let n = name.trimmed.lowercased()
        return old?.name.lowercased() == n ? nil : terms.first { $0.name.lowercased() == n }
    }

    var ignored: Set<String> {
        Set(lines.filter { $0.hasPrefix(Self.ignorePrefix) }.flatMap { $0.dropFirst(Self.ignorePrefix.count).split(separator: ",").map { normal($0.trimmed) } })
    }

    mutating func ignore(_ words: [String]) {
        let all = ignored.union(words.map(normal)).sorted()
        lines.removeAll { $0.hasPrefix(Self.ignorePrefix) }
        if !all.isEmpty { lines.append(Self.ignorePrefix + all.joined(separator: ", ")) }
    }

    mutating func forgetIgnored() { lines.removeAll { $0.hasPrefix(Self.ignorePrefix) } }

    mutating func remove(_ t: Term) {
        if let i = lines.firstIndex(where: { (try? Term.parse($0)) == t }) { lines.remove(at: i) }
    }

    /// Adds a term or replaces `old`. If the name is taken, the variants join that term, which keeps its own settings.
    mutating func put(_ new: Term, replacing old: Term? = nil) throws {
        var t = new
        let tidy = { (s: String) in s.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        t.name = tidy(t.name)
        t.variants = t.variants.map(tidy).filter { !$0.isEmpty }
        if t.name.isEmpty { throw Problem(L("Напишите, как должно быть в тексте.", "Write how it should look in the text.")) }
        if t.variants.isEmpty { throw Problem(L("Напишите, как это слово попадает в расшифровку.", "Write how this word comes out in transcripts.")) }
        // the recognizer drops signs around words before it looks them up
        if let v = t.variants.first(where: { $0.split(separator: " ").contains { !$0.first!.isLetter && !$0.first!.isNumber || !$0.last!.isLetter && !$0.last!.isNumber } }) {
            throw Problem(L("Вариант «\(v)» не сработает: слова в нём должны начинаться и заканчиваться буквой или цифрой.", "The variant “\(v)” will not work: its words must start and end with a letter or a digit."))
        }
        let back = t.line.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil ? (try? Term.parse(t.line)) ?? nil : nil
        if back != t { throw Problem(L("В термине нельзя использовать знак «=», решётку отдельно от слова и звёздочку в начале.", "A term cannot contain “=”, a separate “#” or an asterisk at the start.")) }
        let at = old.flatMap { o in lines.firstIndex { (try? Term.parse($0)) == o } }
        if var same = existing(t.name, except: at == nil ? nil : old), let i = lines.firstIndex(where: { (try? Term.parse($0)) == same }) {
            let have = Set(same.variants.map(normal))
            same.variants += t.variants.filter { !have.contains(normal($0)) }
            if !t.note.isEmpty && t.note != same.note { same.note += t.note }
            lines[i] = same.line
            if let at { lines.remove(at: at) }
        } else if let at {
            lines[at] = t.line
        } else {
            let end = lines.lastIndex { !$0.hasPrefix(Self.ignorePrefix) }.map { $0 + 1 } ?? 0
            lines.insert(t.line, at: end)
        }
    }

    /// Problems worth showing before saving: ordinary Russian words and variants that already belong to another term.
    func warnings(for t: Term, replacing old: Term?, known: ([String]) -> Set<String>) -> [String] {
        var out: [String] = []
        let forms = t.forms
        let plain = known(forms.filter(isCyrillic))
        let bad = forms.filter(plain.contains)
        if !bad.isEmpty {
            out.append(L("Обычные русские слова: \(bad.prefix(4).joined(separator: ", ")). Программа будет заменять их во всех записях.", "Ordinary Russian words: \(bad.prefix(4).joined(separator: ", ")). They will be replaced in every recording."))
        }
        for v in t.variants {
            let parts = normal(v).split(separator: " ").map(String.init)
            if parts.count > 1, parts.allSatisfy(isCyrillic), known(parts).count == Set(parts).count {
                out.append(L("«\(v)» состоит из обычных слов. Такая фраза может встретиться и в обычной речи.", "“\(v)” consists of ordinary words and may occur in normal speech."))
            }
            if parts.count > 4 { out.append(L("«\(v)» длиннее четырёх слов, такие варианты не ищутся.", "“\(v)” is longer than four words. Such variants are not searched for.")) }
        }
        for o in terms where o != old && o.name.lowercased() != t.name.trimmed.lowercased() {
            if let clash = forms.first(where: Set(o.forms).contains) { out.append(L("«\(clash)» уже относится к термину \(o.name).", "“\(clash)” already belongs to the term \(o.name).")) }
        }
        return out
    }
}

/// The user's terms.txt on disk. Every change re-reads the file first, so edits made elsewhere are not lost.
struct GlossaryFile {
    let url: URL
    let template: URL

    func read() throws -> Glossary {
        let fm = FileManager.default
        let real = url.resolvingSymlinksInPath()
        if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil, !fm.fileExists(atPath: url.path) {
            throw Problem(L("Файл словаря сейчас недоступен: terms.txt в папке Transcripts ведёт на другой диск или в другую папку.", "The dictionary file is not available now: terms.txt in the Transcripts folder points to another disk or folder."))
        }
        if !fm.fileExists(atPath: real.path) {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(Data(contentsOf: template), to: real)
        }
        guard let s = String(data: try Data(contentsOf: real), encoding: .utf8) else {
            throw Problem(L("Словарь сохранён не в кодировке UTF-8. Пересохраните файл terms.txt в UTF-8.", "The dictionary is not saved as UTF-8. Save terms.txt again as UTF-8."))
        }
        return Glossary(text: s)
    }

    @discardableResult
    func change(_ edit: (inout Glossary) throws -> Void) throws -> Glossary {
        var g = try read()
        try edit(&g)
        try write(Data(g.text.utf8), to: url.resolvingSymlinksInPath())
        return g
    }

    private func write(_ data: Data, to dest: URL) throws {
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".terms-\(UUID().uuidString).part")
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Problem(L("Не удалось записать словарь. Проверьте место на диске и доступ к папке.", "Could not write the dictionary. Check the disk space and the access to the folder."))
        }
        if rename(tmp.path, dest.path) != 0 {
            unlink(tmp.path)
            throw Problem(L("Не удалось сохранить словарь.", "Could not save the dictionary."))
        }
    }
}

// MARK: - finished transcripts

struct Transcript: Decodable, Sendable {
    struct Word: Decodable, Sendable {
        let w: String
        var orig: String? = nil
        var orig_words: [Word]? = nil
        var s = 0.0, e = 0.0
        var sp: Int? = nil
        init(w: String, orig: String? = nil, s: Double = 0, e: Double = 0, sp: Int? = nil) { (self.w, self.orig, self.s, self.e, self.sp) = (w, orig, s, e, sp) }
    }
    struct Source: Decodable, Sendable { var duration: Double? = nil }
    let version: Int
    let words: [Word]
    var source: Source? = nil
    var speakers: [String: String]? = nil
    var lang: String? = nil   // of the labels in this transcript; none in the first versions, which were Russian only

    private enum LoadError: LocalizedError {
        case format, interval
        var errorDescription: String? {
            switch self {
            case .format: return L("Это не файл результата расшифровки.", "This is not a transcription result.")
            case .interval: return L("В расшифровке неверно указано время начала или конца слова.", "A word in the transcript has an invalid start or end time.")
            }
        }
    }

    /// The recognizer may have been taken over by a hostile recording, so its output is limited.
    static func load(_ url: URL) throws -> Transcript {
        let v = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard v.isRegularFile == true, (v.fileSize ?? 0) < 50_000_000,
              let t = try? JSONDecoder().decode(Transcript.self, from: Data(contentsOf: url)), t.version == 1 else {
            throw LoadError.format
        }
        // Match the recording length limit before converting seconds to hundredths in pending().
        func valid(_ word: Word) -> Bool {
            word.s >= 0 && word.s <= word.e && word.e < 1e6 && (word.orig_words?.allSatisfy(valid) ?? true)
        }
        guard t.words.allSatisfy(valid) else {
            throw LoadError.interval
        }
        return t
    }
}

/// One voice of a finished transcript, with enough text to recognize the person.
struct Voice: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let share: Double         // part of all words
    let quotes: [String]
    var isNamed: Bool { name != "Спикер \(id)" && name != "Speaker \(id)" }
}

func speakerLabel(_ id: Int, _ lang: String?) -> String { (lang == "en" ? "Speaker" : "Спикер") + " \(id)" }

func voices(_ t: Transcript) -> [Voice] {
    var turns: [Int: [[String]]] = [:], count: [Int: Int] = [:], last: Int?
    for w in t.words {
        let sp = w.sp ?? 0
        if sp == last { turns[sp]![turns[sp]!.count - 1].append(w.w) } else { turns[sp, default: []].append([w.w]) }
        count[sp, default: 0] += 1
        last = sp
    }
    let speakers: [(Int, String)] = (t.speakers ?? [:]).compactMap { key, name in
        guard let id = Int(key), id > 0, String(id) == key else { return nil }
        return (id, name)
    }
    let visible = speakers.sorted { $0.0 < $1.0 }.prefix(50)
    return visible.map { id, name in
        // the longest of the first turns: greetings say little about who speaks
        let first = Array((turns[id] ?? []).prefix(12).enumerated())
        let best = first.sorted { ($0.element.count, $1.offset) > ($1.element.count, $0.offset) }.prefix(2).sorted { $0.offset < $1.offset }
        return Voice(id: id, name: String(name.prefix(80)), share: Double(count[id] ?? 0) / Double(max(t.words.count, 1)),
                     quotes: best.map { $0.element.prefix(22).map { String($0.prefix(60)) }.joined(separator: " ") + ($0.element.count > 22 ? "…" : "") })
    }
}

/// A name as `--rename` accepts it: one line, no commas.
func tidyName(_ s: String) -> String {
    let t = s.unicodeScalars.map { $0 == "," || CharacterSet.controlCharacters.union(.newlines).contains($0) ? " " : String($0) }.joined()
    return String(t.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
}

struct Suggestion: Identifiable, Equatable, Sendable {
    let word: String          // base form, as the recognizer writes it
    let seen: [String]        // forms found in the text
    let count: Int
    let example: String
    let guess: String
    var id: String { word }
}

// MARK: - what the dictionary would change

/// (signs before, word, signs after), like EDGE in terms.py
private func split(_ w: String) -> (String, String, String) {
    let sign = { (c: Character) in !(c.isLetter || c.isNumber || c == "_") }
    let a = String(w.prefix(while: sign)), rest = w.dropFirst(a.count)
    let z = String(rest.reversed().prefix(while: sign).reversed())
    return (a, String(rest.dropLast(z.count)), z)
}

/// The same table as Terms.forms.
func replacements(_ terms: [Term]) -> [String: String] {
    var out: [String: String] = [:]
    for t in terms {
        for v in t.variants.map(normal) where !v.isEmpty {
            if out[v] == nil { out[v] = t.name }
            if t.soft { continue }
            let stem = ("йьа".contains(v.last!)) ? v.count - 1 : v.count
            for f in inflected(v) where out[f] == nil { out[f] = "\(t.name)'\(f.dropFirst(stem))" }
        }
    }
    return out
}

/// How many places `transcribe --update-terms` would change: the same steps as heard() and apply() in terms.py.
func pending(_ words: [Transcript.Word], _ glossary: Glossary) -> Int {
    let forms = replacements(glossary.terms)
    var old = Set<String>(), new = Set<String>(), heard: [Transcript.Word] = []
    let key = { (s: Double, w: String) in "\(Int((s * 100).rounded())) \(w)" }
    for w in words {
        guard let o = w.orig else { heard.append(w); continue }
        old.insert(key(w.s, w.w))
        if let original = w.orig_words, !original.isEmpty {
            heard.append(contentsOf: original)
            continue
        }
        let parts = o.split(whereSeparator: \.isWhitespace).map(String.init), step = (w.e - w.s) / Double(max(parts.count, 1))
        for (i, p) in parts.enumerated() { heard.append(.init(w: p, s: w.s + Double(i) * step, e: w.s + Double(i + 1) * step, sp: w.sp)) }
    }
    let cut = heard.map { split($0.w) }
    var i = 0
    while i < heard.count {
        var step = 1
        for k in stride(from: min(4, heard.count - i), to: 0, by: -1) {
            let part = cut[i..<(i + k)]
            if k > 1, part.dropLast().contains(where: { !$0.2.isEmpty }) || part.dropFirst().contains(where: { !$0.0.isEmpty })
                || (i..<(i + k - 1)).contains(where: { heard[$0 + 1].s - heard[$0].e > 1 || heard[$0 + 1].sp != heard[$0].sp }) { continue }
            let text = part.map(\.1).joined(separator: " ")
            var hit = forms[normal(text)]
            if hit == nil, k == 1, text.contains("-") {
                let p = text.components(separatedBy: "-"), q = p.map { forms[normal($0)] ?? $0 }
                if p != q { hit = q.joined(separator: "-") }
            }
            if let hit, hit != text {
                new.insert(key(heard[i].s, part.first!.0 + hit + part.last!.2))
                step = k
                break
            }
        }
        i += step
    }
    return Set(old.symmetricDifference(new).map { $0.prefix { $0 != " " } }).count
}

// MARK: - suggestions

/// Cyrillic words of the transcript that are not in the glossary, with their places.
func unfamiliar(_ words: [Transcript.Word], _ glossary: Glossary) -> [String: [Int]] {
    let skip = skipped(glossary)
    var places: [String: [Int]] = [:]
    for (i, w) in words.enumerated() where w.orig == nil {
        for p in Set(normal(split(w.w).1).split(separator: "-").map(String.init)) where (3...40).contains(p.count) && isCyrillic(p) && !skip.contains(p) {
            places[p, default: []].append(i)
        }
    }
    return places
}

private func skipped(_ g: Glossary) -> Set<String> {
    var skip = g.ignored
    for w in skip { skip.formUnion(allForms(w)) }
    for t in g.terms { for v in t.variants.map(normal) { skip.insert(v); skip.formUnion(inflected(v)) } }
    return skip
}

/// Joins inflected forms, most frequent first. `places`: words that the Russian dictionary does not know either.
func grouped(_ all: [String: [Int]], in words: [Transcript.Word], glossary: Glossary) -> [Suggestion] {
    let limit = 1000   // far above a real recording
    let places = all.count <= limit ? all : Dictionary(uniqueKeysWithValues: all.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(limit).map { ($0.key, $0.value) })
    let skip = skipped(glossary), names = glossary.terms.map { ($0.name, sound($0.name)) }
    var left = Set(places.keys), out: [Suggestion] = [], members: [String: Set<String>] = [:]
    for w in left { for b in bases(w) where !skip.contains(b) { members[b, default: []].insert(w) } }

    func add(_ base: String, _ seen: Set<String>) {
        left.subtract(seen)
        let at = seen.flatMap { places[$0]! }.sorted(), i = at[0]
        let example = words[max(0, i - 4)..<min(words.count, i + 5)].map { String($0.w.prefix(60)) }.joined(separator: " ")
        out.append(Suggestion(word: base, seen: seen.sorted(), count: at.count, example: example, guess: nearest(base, names)?.0 ?? ""))
    }
    // Repeatedly take the base that explains most of the remaining words. On a tie: closer to a known term,
    // then not «датадога» for «датадог» (unless «-ой» was seen), then the form that occurs in the text.
    struct Candidate { let base: String, all: Set<String>, miss: Double, rank: Int }
    let list = members.filter { $0.value.count > 1 }.map { b, all in
        Candidate(base: b, all: all, miss: nearest(b, names)?.1 ?? 9, rank: (b.hasSuffix("а") && !all.contains { $0.hasSuffix("ой") } ? 0 : 2) + (places[b] != nil ? 1 : 0))
    }.sorted { ($0.all.count, $1.miss, $0.rank, $1.base.count, $1.base) > ($1.all.count, $0.miss, $1.rank, $0.base.count, $0.base) }
    for c in list {
        let now = c.all.intersection(left)
        if now.count > 1 { add(c.base, now) }
    }
    // Seen in one form only: «роудмапа» is «роудмап» if that is closer to a known term.
    for w in left {
        let near = bases(w).filter { !skip.contains($0) }.compactMap { b in nearest(b, names).map { (b, $0.1) } }.min { ($0.1, $0.0) < ($1.1, $1.0) }
        add(near?.0 ?? w, [w])
    }
    return out.sorted { ($0.count, $1.word) > ($1.count, $0.word) }
}

/// All steps at once, for tests.
func suggestions(in words: [Transcript.Word], glossary: Glossary, known: ([String]) -> Set<String>) -> [Suggestion] {
    let places = unfamiliar(words, glossary), plain = known(Array(places.keys))
    return grouped(places.filter { !plain.contains($0.key) }, in: words, glossary: glossary)
}

// MARK: - guessing the Latin spelling

private let cyr: [Character: String] = [
    "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
    "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sh",
    "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"]

/// Rough sound of a word, the same for «датадог» and Datadog.
private func sound(_ s: String) -> [UInt8] {
    var t = s.lowercased()
    if t.unicodeScalars.contains(where: { (0x430...0x44F).contains($0.value) }) {
        t = t.replacingOccurrences(of: "дж", with: "j").map { cyr[$0] ?? String($0) }.joined()
    }
    for (a, b) in [("tion", "shn"), ("igh", "ai"), ("ck", "k"), ("ph", "f"), ("th", "t"), ("qu", "kv"), ("x", "ks"), ("ce", "se"), ("ci", "si"), ("cy", "si"),
                   ("ch", "4"), ("sh", "6"), ("zh", "j"), ("c", "k"), ("w", "v"), ("oo", "u"), ("ee", "i"), ("ea", "i"), ("yu", "u"), ("ya", "a"), ("y", "i")] {
        t = t.replacingOccurrences(of: a, with: b)
    }
    var out: [Character] = []
    for c in t where (c.isLetter || c.isNumber) && c != out.last { out.append(c) }
    return Array(String(out).utf8)
}

private func distance(_ a: [UInt8], _ b: [UInt8], limit: Double) -> Double {
    func vowel(_ c: UInt8) -> Bool { c == 97 || c == 101 || c == 105 || c == 111 || c == 117 }
    func near(_ x: UInt8, _ y: UInt8) -> Bool {   // g-j, s-z, 4-6 (ch-sh)
        switch (min(x, y), max(x, y)) { case (103, 106), (115, 122), (52, 54): return true; default: return false }
    }
    if abs(a.count - b.count) > 2 * Int(limit + 1) { return .infinity }
    var row = [0.0]
    for c in b { row.append(row.last! + (vowel(c) ? 0.5 : 1)) }
    for x in a {
        let drop = vowel(x) ? 0.5 : 1
        var prev = row[0], least = Double.infinity
        row[0] += drop
        for j in b.indices {
            let y = b[j], swap = x == y ? 0 : (vowel(x) && vowel(y)) || near(x, y) ? 0.4 : 1
            let best = min(prev + swap, row[j + 1] + drop, row[j] + (vowel(y) ? 0.5 : 1))
            prev = row[j + 1]
            row[j + 1] = best
            least = min(least, best)
        }
        if min(least, row[0]) > limit { return .infinity }
    }
    return row.last!
}

private let commonSounds = commonTerms.map { ($0, sound($0)) }

private func nearest(_ word: String, _ names: [(String, [UInt8])]) -> (String, Double)? {
    let s = sound(word)
    var limit = 0.2 * Double(s.count), best: (String, Double)?
    for list in [names, commonSounds] {
        for (name, t) in list {
            let d = distance(s, t, limit: limit)
            if d <= limit, best == nil || d < best!.1 { best = (name, d); limit = d }
        }
    }
    return best
}

/// Latin spelling of a similar known term, empty if there is none.
func latinGuess(_ word: String, extra: [String] = []) -> String { nearest(word, extra.map { ($0, sound($0)) })?.0 ?? "" }

/// Only pre-fills the field; the user confirms every term.
let commonTerms = """
Ansible,Airflow,Anthropic,Apache,Apple,Android,Angular,Argo,Asana,Atlassian,Auth0,Backend,Backlog,Backup,Bash,BigQuery,Bitbucket,Bitrix,Bloomberg,Bluetooth,Bootstrap,
Bucket,Build,Cassandra,Celery,Chrome,Cisco,ClickHouse,Cloudflare,CloudFormation,CloudFront,CloudWatch,Cluster,Codex,Cognito,Commit,Consul,Container,Copilot,Cursor,Dashboard,
Databricks,Datadog,Dataflow,Debian,Deadline,Deploy,DevOps,Discord,Django,DynamoDB,EC2,Elastic,Elasticsearch,Endpoint,Envoy,Epic,Facebook,Fargate,Feature,Feedback,Figma,Firebase,
Firewall,Flask,Flink,Framework,Frontend,Gemini,Gitea,Golang,Gradle,Grafana,GraphQL,Hadoop,Helm,Heroku,Hotfix,HubSpot,Instagram,Intel,IntelliJ,Istio,Java,JavaScript,Jenkins,Jupyter,
Kafka,Kanban,Keycloak,Kibana,Kotlin,Lambda,Laravel,LinkedIn,Linux,Llama,Loki,Looker,Machine Learning,Marketplace,Maven,Meeting,Merge,Merge Request,Microservice,Milestone,Miro,Mistral,MongoDB,
Monitoring,MySQL,Namespace,Netflix,Next.js,Nginx,Node.js,Notion,NVIDIA,OAuth,Okta,Onboarding,OpenShift,OpenStack,OpenTelemetry,Oracle,PagerDuty,Palo Alto,Pandas,Perplexity,Pipeline,
Podman,Postgres,PostgreSQL,Postman,Power BI,PowerPoint,PowerShell,Product Owner,Prometheus,Pull Request,Pulumi,PyCharm,Python,PyTorch,RabbitMQ,React,Redis,Redshift,Release,Repository,
Review,Roadmap,Rollback,Route 53,Ruby,Rust,Salesforce,SAP,Scrum,Selenium,Sentry,Serverless,ServiceNow,SharePoint,Siemens,Snowflake,SonarQube,Spark,Splunk,Spotify,Spring,Sprint,Stakeholder,
Stripe,Supabase,Swagger,Swift,Tableau,Telegram,TensorFlow,Ticket,Token,Trello,TypeScript,Ubuntu,Unity,Vault,Vercel,VMware,Webhook,WhatsApp,Windows,WordPress,Workflow,Workshop,YouTube,Zabbix,Zapier,Zendesk,Zoom,Bedrock,SageMaker,
account,agreement,alert,allocation,application,approval,assessment,asset,assignment,audit,availability,awareness,benchmark,best practice,billing,branch,budget,business case,
capabilities,capacity,case,challenge,change,change request,checklist,cloud,code review,consulting,contract,customer,customer journey,data,default,delivery,demo,design,developer,discovery,
engineering,enterprise,escalation,estimate,event,findings,governance,handover,headcount,hiring,home office,identity,impact,incident,infrastructure,input,insight,integration,interface,issue,
landing zone,lead,legacy,license,lifecycle,logging,management,manager,mapping,meeting,migration,network,offer,output,outsourcing,owner,partner,patch,performance,policy,portfolio,presales,
pricing,procurement,product,proposal,provider,purchase order,recruiter,remediation,report,reporting,request,resource,response,risk,role,rollout,sales,scope,security,service,session,setup,
showcase,solution,staging,statement of work,storage,strategy,summary,support,task,team lead,template,tender,testing,threat,timeline,tooling,training,troubleshooting,update,use case,user,
deployment,factory,production,project,practice,provisioning,recycle,request for proposal,reusable,revenue,software,sourcing,sovereign,stream,vendor,version,vulnerability,workload
""".split(whereSeparator: { $0 == "," || $0 == "\n" }).map { String($0) }
