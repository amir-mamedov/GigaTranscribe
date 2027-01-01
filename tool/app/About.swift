import SwiftUI

/// The short version of README.
struct AboutView: View {
    @ObservedObject var m: Model
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GigaTranscribe").font(.title).bold()
                        Text(L("Версия \(version)", "Version \(version)")).foregroundStyle(.primary.opacity(0.72))
                    }
                }
                Text(L("Превращает запись созвона в текст с подписями спикеров. Работает полностью на этом Mac, без сети. Рассчитана на русскую речь с английскими IT-терминами: «Google» остаётся «Google», а не превращается в «гугл».",
                       "Turns a recorded call into text with speaker labels. Works entirely on this Mac, without the network. Made for Russian speech with English IT terms: “Google” stays “Google” instead of becoming «гугл»."))
                part(L("Зачем она, если есть другие", "Why this one, when there are others"), "star", [
                    L("Не нужно верить на слово. В пяти похожих открытых программах, которые мы смотрели, сеть во время распознавания доступна. Здесь её закрывает сама macOS, и без этого запрета программа не начнёт работу.",
                      "You do not have to take our word. In the five similar open-source programs we looked at, the network is available during recognition. Here macOS itself blocks it, and without the block the program does not start working."),
                    L("Английские термины пишутся латиницей. Одна строка словаря «API = апиай» исправляет и «апиая», и «апиаем».",
                      "English terms are written in Latin letters. One dictionary line “API = апиай” also corrects «апиая» and «апиаем»."),
                    L("Меньше ошибок в русской речи. На нашем отрывке созвона 5,4% ошибок в словах, у лучшего из проверенных Whisper 7,6%. Отрывок один, словарь составлен с его учётом.",
                      "Fewer errors in Russian speech. On our excerpt of a call 5.4% word errors, against 7.6% for the best Whisper we tested. It is one excerpt, and the dictionary was made with it in mind."),
                    L("Хватает обычного ноутбука. На MacBook Air M1 с 8 ГБ памяти запись в 2,5 часа заняла 11 минут.",
                      "An ordinary laptop is enough. On a MacBook Air M1 with 8 GB of memory a recording of 2.5 hours took 11 minutes."),
                    L("Один экран: запись, число людей, кнопка. Ни аккаунта, ни ключей, ни выбора моделей.",
                      "One screen: a recording, the number of people, a button. No account, keys or models to choose."),
                ])
                part(L("Когда лучше взять другую", "When to take another one"), "arrow.triangle.branch", [
                    L("Термины важнее всего: Whisper large-v3-turbo с подсказками написал верно все 68 терминов отрывка, GigaTranscribe 56. Но распознаёт он примерно в 7 раз медленнее.",
                      "Terms matter most: Whisper large-v3-turbo with hints got all 68 terms of the excerpt right, GigaTranscribe 56. But its recognition is about 7 times slower."),
                    L("Нужны правка текста в окне, диктовка, запись встречи, пересказ, другие языки, Windows или Linux: здесь этого нет.",
                      "You need text editing in the window, dictation, meeting recording, summaries, other languages, Windows or Linux: this program has none of that."),
                ])
                part(L("Как пользоваться", "How to use it"), "play.circle", [
                    L("Перетащите запись, укажите, сколько человек говорит, и нажмите «Расшифровать».", "Drop a recording, say how many people speak, and press Transcribe."),
                    L("После расшифровки проверьте, кто есть кто: программа различает голоса, но не знает имён.", "Afterwards check who is who: the program tells voices apart but does not know the names."),
                    L("В «Подсказках» добавляйте в словарь незнакомые термины. Сам словарь не пополняется, решаете вы.", "In Hints, add unknown terms to the dictionary. It does not grow by itself, you decide."),
                ])
                part(L("Конфиденциальность", "Privacy"), "lock.shield", [
                    L("Записи и расшифровки не покидают Mac. Распознаванию сеть закрыта, это проверяется при каждом запуске.", "Recordings and transcripts do not leave the Mac. The recognizer has no network, and this is checked at every start."),
                    L("Распознаванию видны только выбранная запись, своя рабочая папка и словарь. Оригинал не меняется.", "The recognizer sees only the chosen recording, its own work folder and the dictionary. The original is not changed."),
                    L("Файлы программы перед каждой расшифровкой сверяются с контрольными суммами.", "The program files are compared with their checksums before every transcription."),
                ])
                part(L("Чего ждать от качества", "What quality to expect"), "checkmark.seal", [
                    L("На других записях цифры будут иными, а новые термины надо добавлять в словарь.", "Other recordings will give other numbers, and new terms have to be added to the dictionary."),
                    L("Короткие реплики и перебивания могут попасть не к тому спикеру.", "Short replies and interruptions may go to the wrong speaker."),
                ])
                part(L("Из чего сделана", "What it is made of"), "shippingbox", [
                    L("Речь: GigaAM v4. Голоса: speakrs и модели pyannote. Звук: ffmpeg.", "Speech: GigaAM v4. Voices: speakrs and pyannote models. Sound: ffmpeg."),
                    L("Лицензия MITNC-1.1. У моделей и библиотек свои лицензии.", "Licence MITNC-1.1. The models and libraries have their own licences."),
                ])
                HStack {
                    Button(L("Инструкция", "Instructions")) { open(isRussian ? "README.ru.md" : "README.md") }
                    // opens the browser; the window itself has no network code
                    Button(L("Сравнение на GitHub", "Comparison on GitHub")) { NSWorkspace.shared.open(URL(string: "https://github.com/laroy-sh/GigaTranscribe/blob/main/" + (isRussian ? "README.ru.md" : "README.md"))!) }
                    Button(L("Безопасность", "Security")) { open(isRussian ? "SECURITY.ru.md" : "SECURITY.md") }
                    Button(L("Лицензии", "Licences")) { NSWorkspace.shared.activateFileViewerSelecting([m.bundle.appendingPathComponent("LICENSE"), m.bundle.appendingPathComponent("THIRD_PARTY.md"), m.bundle.appendingPathComponent("licenses")]) }
                }
                .glassButtons()
            }
            .frame(maxWidth: 620, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }
        .belowTitle()
    }

    /// In TextEdit: most Macs have no program of their own for .md files.
    private func open(_ name: String) {
        NSWorkspace.shared.open([m.bundle.appendingPathComponent(name)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func part(_ title: String, _ icon: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline)
            ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

/// Finished transcripts, the newest first.
struct TranscriptsView: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if m.recent.isEmpty {
                Spacer()
                Text(L("Здесь появятся готовые расшифровки.", "Finished transcripts will appear here.")).foregroundStyle(.primary.opacity(0.72)).frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(m.recent) { r in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.name).font(.headline).lineLimit(1).truncationMode(.middle).help(r.name)
                            Text(r.made.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: isRussian ? "ru" : "en")))).font(.callout).foregroundStyle(.primary.opacity(0.72))
                        }
                        Spacer()
                        Button(L("Открыть", "Open")) { m.open(r.json) }.accessibilityLabel(L("Открыть \(r.name)", "Open \(r.name)"))
                        Button(L("Подсказки", "Hints")) { m.result = r.json; m.tab = .hints }.accessibilityLabel(L("Подсказки: \(r.name)", "Hints: \(r.name)"))
                        Button { m.reveal(r.json) } label: { Image(systemName: "folder") }.help(L("Показать в Finder", "Show in Finder")).accessibilityLabel(L("Показать в Finder: \(r.name)", "Show in Finder: \(r.name)"))
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { m.open(r.json) }
                }
                .sheetOfText()
            }
            HStack {
                Spacer()
                Button(L("Открыть папку Transcripts", "Open the Transcripts Folder")) { NSWorkspace.shared.open(m.folder) }
            }
        }
        .padding()
        .onAppear { m.reload() }
    }
}
