import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate {
    var model: Model?
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationDidBecomeActive(_ n: Notification) { model?.reload() }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.phase == .running else { return .terminateNow }
        let a = NSAlert()
        a.messageText = L("Расшифровка ещё идёт", "The transcription is still running")
        a.informativeText = L("Если выйти, она остановится. Готовые этапы сохранятся, и следующий запуск продолжит с этого места.", "If you quit, it stops. Finished stages are saved, and the next run continues from there.")
        a.addButton(withTitle: L("Продолжить расшифровку", "Continue"))
        a.addButton(withTitle: L("Остановить и выйти", "Stop and Quit"))
        return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ n: Notification) { model?.quit() }
}

@main struct TranscribeApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var model: Model

    init() {
        // macOS keeps pictures of windows for restoring them: ours show words from recordings.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false, "ApplePersistenceIgnoreState": true])
        let here = Bundle.main.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()
        _model = StateObject(wrappedValue: Model(bundle: here, home: FileManager.default.homeDirectoryForCurrentUser))
    }

    /// A minimized window comes back: otherwise the command would seem to do nothing.
    private func show(_ tab: Model.Tab) {
        model.tab = tab
        NSApp.windows.first { $0.canBecomeMain || $0.isMiniaturized }.map { $0.deminiaturize(nil); $0.makeKeyAndOrderFront(nil) }
    }

    var body: some Scene {
        Window("GigaTranscribe", id: "main") {
            MainView(m: model).onAppear {
                delegate.model = model; model.applyLook()
                NSApp.windows.forEach { $0.isRestorable = false }
            }
            // While a recording is processed the window stays: it shows the progress and the Stop button. Quitting asks first.
            .onChange(of: model.phase == .running) { _, running in
                for w in NSApp.windows where w.canBecomeMain {
                    if running { w.styleMask.remove(.closable) } else { w.styleMask.insert(.closable) }
                }
            }
        }
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(replacing: .appInfo) { Button(L("О программе GigaTranscribe", "About GigaTranscribe")) { show(.about) } }
            CommandGroup(replacing: .newItem) {
                Button(L("Открыть запись…", "Open Recording…")) { show(.run); model.pick() }.keyboardShortcut("o").disabled(model.busy || model.edit != nil || model.naming != nil)
                Menu(L("Последние расшифровки", "Recent Transcripts")) {
                    ForEach(model.recent.prefix(10)) { r in Button(r.name) { model.open(r.json) } }
                    if model.recent.isEmpty { Text(L("пока нет", "none yet")) } else { Divider() }
                    Button(L("Показать все", "Show All")) { show(.transcripts) }
                }
            }
        }
    }
}
