import AppKit

@MainActor private var checked: [String: Bool] = [:]   // the same transcript is looked through after every change

/// Words the macOS Russian dictionary knows. Works on this Mac, learns nothing.
/// One word per call: in a joined text macOS skips the word right after each misspelled one.
@MainActor func knownRussian(_ words: [String]) -> Set<String> {
    let c = NSSpellChecker.shared, tag = NSSpellChecker.uniqueSpellDocumentTag()
    defer { c.closeSpellDocument(withTag: tag) }
    func ok(_ w: String) -> Bool {
        c.checkSpelling(of: w, startingAt: 0, language: "ru", wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).location == NSNotFound
    }
    // Names and places are known only with a capital letter.
    return Set(words).filter { w in
        if let hit = checked[w] { return hit }
        let good = ok(w) || ok(w.prefix(1).uppercased() + w.dropFirst())
        checked[w] = good
        return good
    }
}

@MainActor var russianAvailable: Bool { NSSpellChecker.shared.availableLanguages.contains { $0.hasPrefix("ru") } }
