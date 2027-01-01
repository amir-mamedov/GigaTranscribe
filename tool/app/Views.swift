import SwiftUI
import UniformTypeIdentifiers

// View state lives in small objects: @State is a macro now, and its plugin comes only with Xcode, not with the Command Line Tools.
final class Flag: ObservableObject { @Published var on = false }
final class Search: ObservableObject { @Published var text = ""; @Published var chosen: Term.ID?; @Published var deleting: Term? }
final class Draft: ObservableObject {
    @Published var name: String
    @Published var variants: String
    @Published var soft: Bool
    @Published var problem: String?
    init(_ t: Term) { name = t.name; variants = t.variants.joined(separator: ", "); soft = t.soft }
}

// Liquid Glass needs macOS 26; earlier systems get the usual look.
extension View {
    @ViewBuilder func mainButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent).tint(.indigo).controlSize(.extraLarge) } else { buttonStyle(.borderedProminent).tint(.indigo).controlSize(.large) }
    }
    @ViewBuilder func glassButtons() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass).controlSize(.large) } else { controlSize(.large) }
    }
    func card(over: Bool = false) -> some View { modifier(Card(over: over)) }
    /// The title has no background of its own, so scrolled text must end below it.
    func belowTitle() -> some View { clipped().padding(.top, 1) }
    /// Long text stays on a calm, nearly opaque sheet.
    func sheetOfText() -> some View {
        scrollContentBackground(.hidden).background(Color(nsColor: .textBackgroundColor).opacity(0.78)).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Only the picture is coloured: green and red letters are hard to read on light glass.
func sign(_ text: String, _ icon: String, _ colour: Color) -> some View {
    Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(colour) }
}

struct Card: ViewModifier {
    let over: Bool   // a file is being dragged over it
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26, *) { content.padding(20).glassEffect(over ? .regular.tint(.indigo.opacity(0.45)) : .regular, in: shape) }
        else { content.padding(20).background(.regularMaterial, in: shape).overlay(shape.fill(over ? Color.indigo.opacity(0.3) : .clear)) }
    }
}

/// The window is a pane of frosted glass: what lies behind it on the desktop shines through. No colours of our own.
struct Backdrop: NSViewRepresentable {
    final class Pane: NSVisualEffectView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.titlebarAppearsTransparent = true }   // no opaque strip above lists
    }
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = Pane()
        v.material = .underWindowBackground; v.blendingMode = .behindWindow; v.state = .active
        v.setAccessibilityElement(false)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension Model {
    func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = mediaTypes.compactMap { UTType(filenameExtension: $0) }
        p.prompt = L("Выбрать", "Choose")
        if p.runModal() == .OK, let u = p.url { choose(u) }
    }
}

struct MainView: View {
    @ObservedObject var m: Model
    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { m.tab }, set: { if let t = $0 { m.tab = t } })) {
                item(L("Расшифровка", "Transcribe"), "waveform").tag(Model.Tab.run)
                item(L("Готовые", "Transcripts"), "doc.text").tag(Model.Tab.transcripts)
                item(L("Подсказки", "Hints"), "lightbulb").badge(m.hints.filter { $0.count > 1 }.count).tag(Model.Tab.hints)
                item(L("Словарь", "Dictionary"), "character.book.closed").tag(Model.Tab.dictionary)
                item(L("О программе", "About"), "info.circle").tag(Model.Tab.about)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Picker(L("Оформление", "Appearance"), selection: $m.look) {
                        symbol("sun.max", L("Светлая тема", "Light")).tag(Model.Look.light)
                        symbol("moon", L("Тёмная тема", "Dark")).tag(Model.Look.dark)
                        Text(L("Авто", "Auto")).tag(Model.Look.system)
                    }
                    .help(L("Светлая тема, тёмная или как в macOS", "Light, dark or the same as macOS"))
                    Picker("Язык / Language", selection: $m.russian) { Text("Русский").tag(true); Text("English").tag(false) }.disabled(m.busy)
                }
                .pickerStyle(.segmented).labelsHidden().padding(12)
            }
        } detail: {
            Group { switch m.tab {
            case .run: RunView(m: m).navigationTitle(L("Расшифровка", "Transcribe"))
            case .transcripts: TranscriptsView(m: m).navigationTitle(L("Готовые расшифровки", "Transcripts"))
            case .about: AboutView(m: m).navigationTitle(L("О программе", "About"))
            case .hints: HintsView(m: m).navigationTitle(L("Подсказки", "Hints"))
            case .dictionary: DictionaryView(m: m).navigationTitle(L("Словарь", "Dictionary"))
            } }
            .background(Backdrop().ignoresSafeArea())
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .frame(minWidth: 820, minHeight: 540)
        .sheet(item: $m.edit) { TermEditor(m: m, edit: $0) }
        .background(Color.clear.sheet(item: $m.naming) { NamesEditor(m: m, naming: $0) })
        .alert(L("Не получилось", "That did not work"), isPresented: Binding(get: { m.error != nil }, set: { if !$0 { m.error = nil } })) {
            Button(L("Понятно", "OK")) {}
        } message: { Text(m.error ?? "") }
    }

    /// A segmented control reads only the description inside the picture.
    private func symbol(_ name: String, _ words: String) -> Image { Image(nsImage: NSImage(systemSymbolName: name, accessibilityDescription: words) ?? NSImage()) }

    private func item(_ title: String, _ icon: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(.indigo) }
    }
}

struct Ring: View {
    let progress: Double?
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.18), lineWidth: 12)
            if let p = progress {
                Circle().trim(from: 0, to: max(p, 0.005)).rotation(.degrees(-90))
                    .stroke(LinearGradient(colors: [.indigo, .teal], startPoint: .top, endPoint: .bottom), style: .init(lineWidth: 12, lineCap: .round))
                    .animation(still ? nil : .easeOut(duration: 0.4), value: p)
                Text("\(Int(p * 100)) %").font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
            } else { ProgressView().controlSize(.large) }
        }
        .frame(width: 150, height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Ход расшифровки", "Transcription progress")).accessibilityValue(progress.map { "\(Int($0 * 100)) %" } ?? L("идёт", "running"))
    }
}

struct RunView: View {
    @ObservedObject var m: Model
    @StateObject private var over = Flag()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    if m.phase == .running { running } else {
                        source
                        people
                        Button(action: m.start) { Label(L("Расшифровать", "Transcribe"), systemImage: "sparkles").padding(.horizontal, 10) }
                            .mainButton().keyboardShortcut(.defaultAction).disabled(m.file == nil || m.busy)
                        outcome
                    }
                }
                .frame(maxWidth: 620)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .belowTitle()
            Label(L("Запись обрабатывается на этом Mac. У распознавания нет доступа в сеть.", "Recordings are processed on this Mac. The recognizer has no network access."), systemImage: "lock.fill")
                .font(.callout).foregroundStyle(.primary.opacity(0.72)).padding(.bottom, 14).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first, u.isFileURL, !m.busy else { return false }
            if urls.count > 1 { m.error = L("Перетащите одну запись: они обрабатываются по очереди.", "Drop one recording: they are processed one at a time."); return false }
            m.choose(u)
            return true
        } isTargeted: { over.on = $0 && !m.busy }
    }

    private var emblem: some View {
        Image(systemName: "waveform").foregroundStyle(LinearGradient(colors: scheme == .dark ? [.white, .cyan] : [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)).accessibilityHidden(true)
    }

    @ViewBuilder private var source: some View {
        if let file = m.file {
            HStack(spacing: 16) {
                emblem.font(.system(size: 30, weight: .medium))
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.lastPathComponent).font(.headline).lineLimit(2).truncationMode(.middle)
                    if let n = m.length, let t = m.expected { Text(L("Длина \(clock(n)). Расшифровка займёт \(roughly(t)).", "Length \(clock(n)). The transcription will take \(roughly(t)).")).foregroundStyle(.primary.opacity(0.72)) }
                    else if m.measuring { Text(L("Считаю, сколько это займёт…", "Estimating the time…")).foregroundStyle(.primary.opacity(0.72)) }
                    Text(L("Оригинал не изменится", "The original stays unchanged")).foregroundStyle(.primary.opacity(0.72))
                }
                Spacer()
                Button(L("Другой файл…", "Another File…"), action: m.pick)
            }
            .disabled(m.busy).card(over: over.on)
        } else {
            VStack(spacing: 10) {
                emblem.font(.system(size: 54, weight: .medium)).padding(.bottom, 4)
                Text(L("Перетащите сюда запись", "Drop a recording here")).font(.title2).bold()
                Text(L("Видео или звук, одним файлом", "Video or audio, one file")).foregroundStyle(.primary.opacity(0.72))
                Button(L("Выбрать файл…", "Choose File…"), action: m.pick).glassButtons().padding(.top, 6)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .disabled(m.busy).card(over: over.on)
        }
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Stepper(value: $m.speakers, in: 1...20) { Text(L("Сколько человек говорит: \(m.speakers)", "People speaking: \(m.speakers)")).monospacedDigit() }
                    .disabled(m.unknownSpeakers)
                Spacer()
                Toggle(L("Не знаю", "Not sure"), isOn: $m.unknownSpeakers)
                    .help(L("Программа посчитает сама, но часто находит лишних людей", "The program will count by itself, but often finds too many people"))
            }
            if !m.unknownSpeakers {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], alignment: .leading, spacing: 10) {
                    ForEach(0..<m.speakers, id: \.self) { i in
                        NameField(text: $m.names[i], label: L("Имя \(i + 1)", "Name \(i + 1)"), choices: m.usedNames)
                    }
                }
                Text(L("Имена по желанию. После расшифровки вы проверите, кто есть кто.", "Names are optional. After the transcription you check who is who.")).font(.callout).foregroundStyle(.primary.opacity(0.72))
            }
        }
        .disabled(m.busy).card()
    }

    private var running: some View {
        VStack(spacing: 18) {
            Ring(progress: m.progress)
            Text(m.status).font(.title3)
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                let left = m.left(at: awake())
                Text(left.map { L("Осталось \(roughly($0))", "\(roughly($0).prefix(1).uppercased() + roughly($0).dropFirst()) left") } ?? L("Осталось немного или нужно больше времени, чем обычно", "Almost done, or it takes longer than usual")).monospacedDigit().foregroundStyle(.primary.opacity(0.72))
                    .opacity(left == nil && m.expected == nil ? 0 : 1)   // nothing is known yet
            }
            Text(m.file?.lastPathComponent ?? "").foregroundStyle(.primary.opacity(0.72)).lineLimit(1).truncationMode(.middle)
            Button(L("Остановить", "Stop"), systemImage: "stop.fill", action: m.stop).glassButtons()
        }
        .frame(maxWidth: .infinity).padding(.vertical, 26).card()
    }

    @ViewBuilder private var outcome: some View {
        switch m.phase {
        case .done(let json, let notes):
            VStack(alignment: .leading, spacing: 12) {
                sign(L("Расшифровка готова", "Transcript ready"), "checkmark.circle.fill", .green).font(.title3).bold()
                ForEach(Array(notes.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
                let n = m.result == json ? m.hints.filter { $0.count > 1 }.count : 0
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                    if let t = m.textFile(json) { action(L("Открыть текст", "Open Text"), "doc.text") { NSWorkspace.shared.open(t) } }
                    action(L("Показать в Finder", "Show in Finder"), "folder") { m.reveal(json) }
                    action(L("Имена спикеров…", "Speaker Names…"), "person.2") { m.nameSpeakers(json) }.disabled(m.busy || m.loadingSpeakers)
                    action(n > 0 ? L("Незнакомые слова: \(n)", "Unknown Words: \(n)") : L("Незнакомые слова", "Unknown Words"), "lightbulb") { m.result = json; m.tab = .hints }
                }
                if m.renaming || m.loadingSpeakers { ProgressView().controlSize(.small) }
                else if let n = m.nameNote, n.json == json { Text(n.text).foregroundStyle(.primary.opacity(0.72)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).card()
        case .failed(let why):
            sign(why, "exclamationmark.triangle.fill", .red).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).card()
        case .stopped:
            Text(L("Остановлено. Если запустить эту запись снова, готовые этапы не повторятся.", "Stopped. If you start this recording again, the finished stages are not repeated.")).foregroundStyle(.primary.opacity(0.72))
        default: EmptyView()
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(title, systemImage: icon).frame(maxWidth: .infinity) }.glassButtons()
    }
}

/// A text field with a menu of names used before.
struct NameField: View {
    @Binding var text: String
    let label: String
    let choices: [String]
    var body: some View {
        HStack(spacing: 4) {
            TextField(label, text: $text).textFieldStyle(.roundedBorder).accessibilityLabel(label)
                .autocorrectionDisabled().writingToolsBehavior(.disabled)
            if !choices.isEmpty {
                Menu { ForEach(choices, id: \.self) { n in Button(n) { text = n } } } label: { Image(systemName: "chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(L("Выбрать имя", "Choose a name"))
            }
        }
    }
}

final class NamesDraft: ObservableObject {
    @Published var names: [Int: String]
    init(_ n: [Int: String]) { names = n }
}

struct NamesEditor: View {
    @ObservedObject var m: Model
    let naming: Model.Naming
    @Environment(\.dismiss) private var dismiss
    @StateObject private var d: NamesDraft

    init(m: Model, naming: Model.Naming) {
        self.m = m
        self.naming = naming
        _d = StateObject(wrappedValue: NamesDraft(naming.names))
    }

    var body: some View {
        let typed = naming.names.values.filter { !$0.isEmpty }.sorted(), choices = typed + m.usedNames.filter { !typed.contains($0) }
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Кто есть кто", "Who Is Who")).font(.title2).bold()
            Text(L("Программа различает голоса, но не знает, чьи они. Проверьте по фразам.", "The program tells voices apart but does not know whose they are. Check by the phrases.")).foregroundStyle(.secondary)
            if naming.voices.count < 4 { list(choices) } else { ScrollView { list(choices).padding(2) }.frame(height: 420) }
            HStack {
                if naming.voices.count == 2 {
                    Button(L("Поменять местами", "Swap")) {
                        let (a, b) = (naming.voices[0].id, naming.voices[1].id), old = d.names
                        d.names[a] = old[b] ?? ""; d.names[b] = old[a] ?? ""
                    }
                }
                Spacer()
                Button(L("Отмена", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Подписать", "Apply Names")) { m.rename(naming, d.names); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.indigo)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private func list(_ choices: [String]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(naming.voices) { v in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        NameField(text: Binding(get: { d.names[v.id] ?? "" }, set: { d.names[v.id] = $0 }), label: speakerLabel(v.id, naming.lang), choices: choices).frame(width: 260)
                        Text(L("говорит \(Int((v.share * 100).rounded())) % слов", "\(Int((v.share * 100).rounded()))% of the words")).foregroundStyle(.secondary)
                    }
                    ForEach(Array(v.quotes.enumerated()), id: \.offset) { Text(L("«\($0.element)»", "“\($0.element)”")).font(.callout).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HintsView: View {
    @ObservedObject var m: Model
    @StateObject private var rare = Flag()
    private var shown: [Suggestion] { rare.on ? m.hints : m.hints.filter { $0.count > 1 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(L("Расшифровка:", "Transcript:"), selection: $m.result) {
                    if m.results.isEmpty { Text(L("пока нет", "none yet")).tag(URL?.none) }
                    ForEach(m.results, id: \.self) { Text($0.deletingLastPathComponent().lastPathComponent).tag(URL?.some($0)) }
                }
                .fixedSize().disabled(m.busy)
                Button(L("Имена спикеров…", "Speaker Names…")) { if let r = m.result { m.nameSpeakers(r) } }.disabled(m.result == nil || m.busy || m.loadingSpeakers)
                Spacer()
                if m.hintsProblem == nil {
                    Toggle(L("Показывать редкие", "Show rare ones"), isOn: $rare.on).help(L("Слова, которые встретились один раз", "Words that occurred once"))
                }
            }
            if m.hintsProblem == nil {
                Text(L("Этих слов нет в русском словаре. Если это термин, добавьте его, и дальше он будет написан правильно.", "These words are not in the Russian dictionary. If one is a term, add it, and it will be spelled correctly from now on.")).foregroundStyle(.primary.opacity(0.72))
            }
            if let p = m.hintsProblem {
                Spacer(); Text(p).frame(maxWidth: .infinity); Spacer()
            } else if m.searching && m.hints.isEmpty {
                Spacer(); ProgressView(L("Ищу незнакомые слова…", "Looking for unknown words…")).frame(maxWidth: .infinity); Spacer()
            } else if shown.isEmpty {
                Spacer()
                Text(m.results.isEmpty ? L("Подсказки появятся после первой расшифровки.", "Hints appear after the first transcription.")
                     : m.hints.isEmpty ? L("Новых незнакомых слов нет.", "No new unknown words.") : L("Повторяющихся незнакомых слов нет. Редких: \(m.hints.count).", "No repeated unknown words. Rare ones: \(m.hints.count)."))
                    .foregroundStyle(.primary.opacity(0.72)).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(shown) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(s.word).font(.headline)
                                Text(times(s.count)).foregroundStyle(.primary.opacity(0.72))
                                if !s.guess.isEmpty { Text(L("похоже на \(s.guess)", "looks like \(s.guess)")).foregroundStyle(.primary.opacity(0.72)) }
                            }
                            Text("…\(s.example)…").font(.callout).foregroundStyle(.primary.opacity(0.72)).lineLimit(2)
                        }
                        Spacer()
                        Button(L("Не предлагать", "Ignore")) { m.ignore(s) }.accessibilityLabel(L("Не предлагать \(s.word)", "Ignore \(s.word)"))
                        Button(L("Добавить…", "Add…")) { m.add(s) }.accessibilityLabel(L("Добавить \(s.word)", "Add \(s.word)"))
                    }
                    .padding(.vertical, 5)
                }
                .sheetOfText()
            }
            if m.loadingSpeakers {
                ProgressView(L("Загружаю реплики…", "Loading speaker excerpts…")).controlSize(.small)
            } else if m.fixing || m.renaming {
                HStack { ProgressView().controlSize(.small); Text(m.renaming ? L("Подписываю имена…", "Applying the names…") : L("Исправляю расшифровку…", "Correcting the transcript…")) }
            } else {
                HStack {
                    if m.correctable > 0 { Text(L("Словарь исправит в этой расшифровке мест: \(m.correctable). Распознавать заново не нужно.", "Places the dictionary will correct in this transcript: \(m.correctable). No need to recognize again.")) }
                    else if let n = m.nameNote, n.json == m.result { Text(n.text).foregroundStyle(.primary.opacity(0.72)).textSelection(.enabled) }
                    else if let n = m.fixNote { Text(n).foregroundStyle(.primary.opacity(0.72)).textSelection(.enabled) }
                    Spacer()
                    Button(L("Исправить эту расшифровку", "Correct This Transcript"), action: m.fixTranscript)
                        .disabled(m.correctable == 0 || m.busy)
                        .help(L("Применить словарь к уже готовой расшифровке. Файлы с вашими правками сохранятся рядом.", "Apply the dictionary to the finished transcript. Files you edited are kept next to it."))
                }
            }
        }
        .padding()
    }

    private func times(_ n: Int) -> String {
        if !isRussian { return n == 1 ? "once" : "\(n) times" }
        let few = (2...4).contains(n % 10) && !(12...14).contains(n % 100)
        return "\(n) \(few ? "раза" : "раз")"
    }
}

struct DictionaryView: View {
    @ObservedObject var m: Model
    @StateObject private var search = Search()
    private var shown: [Term] {
        let q = normal(search.text.trimmed)
        return q.isEmpty ? m.glossary.terms : m.glossary.terms.filter { normal($0.name).contains(q) || $0.variants.contains { normal($0).contains(q) } }
    }
    private var term: Term? { shown.first { $0.id == search.chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let b = m.glossary.broken {
                sign(b.problem, "exclamationmark.triangle.fill", .red)
                HStack {
                    Text(b.text).font(.body.monospaced()).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    Button(L("Исправить…", "Correct…")) { m.edit = .init(old: nil, term: Term(name: "", variants: [b.text.trimmed.replacingOccurrences(of: "=", with: " ").trimmed]), broken: b.text) }
                    Button(L("Удалить строку", "Delete Line")) { m.removeBroken(b.text) }
                }
            }
            TextField(L("Поиск", "Search"), text: $search.text).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            Table(shown, selection: $search.chosen) {
                TableColumn(L("Как писать", "Spelling")) { Text($0.name) }.width(min: 110, ideal: 150, max: 220)
                TableColumn(L("Как попадает в расшифровку", "Comes out as")) { Text($0.variants.joined(separator: ", ")).help($0.variants.joined(separator: ", ")) }
                TableColumn(L("Склонения", "Endings")) { Text($0.soft ? L("по-русски", "Russian") : L("латиницей", "Latin")) }.width(90)
            }
            .sheetOfText()
            .contextMenu(forSelectionType: Term.ID.self) { ids in
                if let t = shown.first(where: { ids.contains($0.id) }) {
                    Button(L("Изменить…", "Edit…")) { m.edit = .init(old: t, term: t) }
                    Button(L("Удалить…", "Delete…"), role: .destructive) { search.deleting = t }
                }
            } primaryAction: { ids in
                if let t = shown.first(where: { ids.contains($0.id) }) { m.edit = .init(old: t, term: t) }
            }
            HStack {
                Button(L("Добавить…", "Add…")) { m.edit = .init(old: nil, term: Term(name: "", variants: [])) }
                Button(L("Изменить…", "Edit…")) { if let term { m.edit = .init(old: term, term: term) } }.disabled(term == nil)
                Button(L("Удалить…", "Delete…")) { search.deleting = term }.disabled(term == nil)
                Spacer()
                if !m.glossary.ignored.isEmpty {
                    Button(L("Вернуть скрытые подсказки", "Restore Ignored Hints"), action: m.forgetIgnored)
                }
            }
        }
        .padding()
        .alert(L("Удалить термин «\(search.deleting?.name ?? "")»?", "Delete the term “\(search.deleting?.name ?? "")”?"), isPresented: Binding(get: { search.deleting != nil }, set: { if !$0 { search.deleting = nil } })) {
            Button(L("Удалить", "Delete"), role: .destructive) { if let t = search.deleting { m.remove(t) } }
            Button(L("Отмена", "Cancel"), role: .cancel) {}
        } message: { Text(L("Новые расшифровки не будут его исправлять. Готовые не изменятся, пока вы сами их не исправите.", "New transcripts will no longer correct it. Finished ones stay as they are until you correct them.")) }
    }
}

struct TermEditor: View {
    @ObservedObject var m: Model
    let edit: Model.Edit
    @Environment(\.dismiss) private var dismiss
    @StateObject private var d: Draft

    init(m: Model, edit: Model.Edit) {
        self.m = m
        self.edit = edit
        _d = StateObject(wrappedValue: Draft(edit.term))
    }

    private var term: Term {
        Term(name: d.name.trimmed, variants: d.variants.split(separator: ",").map(\.trimmed).filter { !$0.isEmpty }, soft: d.soft, note: edit.old?.note ?? "")
    }

    var body: some View {
        let same = m.glossary.existing(d.name, except: edit.old)
        let t = { var t = term; if let same { t.soft = same.soft; t.name = same.name }; return t }()
        VStack(alignment: .leading, spacing: 14) {
            Text(edit.old == nil ? L("Новый термин", "New Term") : L("Термин", "Term")).font(.title2).bold()
            if let h = edit.hint { Text("…\(h.example)…").foregroundStyle(.secondary).lineLimit(3) }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Как писать", "Spelling"))
                TextField("Datadog", text: $d.name).accessibilityLabel(L("Как писать", "Spelling")).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Как попадает в расшифровку, через запятую", "Comes out as, comma separated"))
                TextField("датадог, дата дог", text: $d.variants).accessibilityLabel(L("Как попадает в расшифровку, через запятую", "Comes out as, comma separated")).textFieldStyle(.roundedBorder)
                Text(L("Достаточно начальной формы, склонения программа найдёт сама.", "The basic form is enough, the program finds the Russian endings itself.")).font(.callout).foregroundStyle(.secondary)
            }
            if let same { Text(L("Такой термин уже есть. Вариант добавится к нему: \(same.name) = \(same.variants.joined(separator: ", "))", "This term exists already. The variant will be added to it: \(same.name) = \(same.variants.joined(separator: ", "))")).foregroundStyle(.secondary) }
            else { Toggle(L("Слово обрусело, склонения оставлять русскими", "Used as a Russian word, keep its endings Russian"), isOn: $d.soft) }
            if let v = t.variants.first, !t.name.isEmpty { Text(sample(t, normal(v))).foregroundStyle(.secondary) }
            ForEach(t.name.isEmpty ? [] : m.glossary.warnings(for: t, replacing: edit.old, known: knownRussian), id: \.self) {
                sign($0, "exclamationmark.triangle", .orange)
            }
            if let p = d.problem { sign(p, "exclamationmark.triangle.fill", .red) }
            HStack {
                Spacer()
                Button(L("Отмена", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Сохранить", "Save")) {
                    d.problem = m.save(t, for: edit)
                    if d.problem == nil { dismiss() }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.indigo).disabled(t.name.isEmpty || t.variants.isEmpty)
            }
        }
        .autocorrectionDisabled()
        .writingToolsBehavior(.disabled)
        .padding(22)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sample(_ t: Term, _ v: String) -> String {
        guard let f = inflected(v).first(where: { $0.hasSuffix("е") }) else { return L("Будет: \(v) → \(t.name)", "Result: \(v) → \(t.name)") }
        let tail = f.dropFirst(f.commonPrefix(with: v).count)
        return L("Будет: ", "Result: ") + "\(v) → \(t.name), \(f) → " + (t.soft ? f : "\(t.name)'\(tail)")
    }
}
