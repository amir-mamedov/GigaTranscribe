import Foundation

/// The recognizer and the models. The window in Applications is a copy, everything else stays in the protected folder.
func programFolder(of app: URL) -> URL {
    let beside = app.resolvingSymlinksInPath().deletingLastPathComponent()
    let whole = beside.path != "/Applications" && FileManager.default.fileExists(atPath: beside.appendingPathComponent("MANIFEST.sha256").path)
    return whole ? beside : URL(fileURLWithPath: "/Library/Application Support/OfflineTranscriber")
}

/// Messages come in pairs: L(Russian, English).
nonisolated(unsafe) var isRussian = (UserDefaults.standard.string(forKey: "language") ?? Locale.preferredLanguages.first ?? "en").hasPrefix("ru")

func L(_ ru: String, _ en: String) -> String { isRussian ? ru : en }
