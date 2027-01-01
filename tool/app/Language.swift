import Foundation

/// Messages come in pairs: L(Russian, English).
nonisolated(unsafe) var isRussian = (UserDefaults.standard.string(forKey: "language") ?? Locale.preferredLanguages.first ?? "en").hasPrefix("ru")

func L(_ ru: String, _ en: String) -> String { isRussian ? ru : en }
