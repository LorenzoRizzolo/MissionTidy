import Foundation

/// UI strings: English by default, Italian when it is the user's preferred language.
enum L {
    private static let italian = Locale.preferredLanguages.first?.hasPrefix("it") ?? false
    private static func t(_ en: String, _ it: String) -> String { italian ? it : en }

    static var grantAccess: String { t("⚠︎ Grant Accessibility permission…", "⚠︎ Concedi permesso Accessibilità…") }
    static var enabled: String { t("Enabled", "Attivo") }
    static var help: [String] {
        italian
            ? ["In Mission Control, passa sopra una finestra:",
               "  ● rosso / ⌘W  chiudi finestra",
               "  ● giallo / ⌘M  minimizza finestra",
               "  ⌘Q  esci dall'app della finestra"]
            : ["In Mission Control, hover a window:",
               "  ● red / ⌘W  close window",
               "  ● yellow / ⌘M  minimize window",
               "  ⌘Q  quit the window's app"]
    }
    static var launchAtLogin: String { t("Launch at login", "Apri al login") }
    static var diagnostics: String {
        t("Diagnostics: record on next Mission Control opening", "Diagnostica: registra alla prossima apertura di Mission Control")
    }
    static var quit: String { t("Quit", "Esci") }
    static var loginError: String { t("Could not change launch at login", "Impossibile modificare l'apertura al login") }
}
