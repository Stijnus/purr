import Foundation

func L(_ english: String, _ args: CVarArg...) -> String {
    L10n.t(english, args)
}

/// In-app localization backed by Xcode's compiled String Catalog
/// (`Purr/Resources/Localizable.xcstrings` → `<lang>.lproj/Localizable.strings`).
/// Every interface string is written in English at the call site; missing keys
/// fall back to English cleanly, and switching languages updates live without
/// restarting the app.
enum L10n {
    static var languageCode: String = "en"

    private static let cacheLock = NSLock()
    private static var tableCache: [String: [String: String]] = [:]

    static func apply(language: AppLanguage) {
        switch language {
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            languageCode = preferred.hasPrefix("nl") ? "nl" : "en"
        case .english:
            languageCode = "en"
        case .dutch:
            languageCode = "nl"
        }
    }

    static func t(_ english: String, _ args: [CVarArg]) -> String {
        let template: String
        if languageCode != "en", let localized = strings(for: languageCode)[english] {
            template = localized
        } else {
            template = english
        }
        guard !args.isEmpty else { return template }
        return String(format: template, arguments: args)
    }

    /// Loaded from the compiled `nl.lproj/Localizable.strings` resource built
    /// from `Purr/Resources/Localizable.xcstrings`.
    static var dutch: [String: String] {
        strings(for: "nl")
    }

    static func strings(for code: String, in bundle: Bundle = .main) -> [String: String] {
        guard code != "en" else { return [:] }
        if bundle === Bundle.main {
            cacheLock.lock()
            if let cached = tableCache[code] {
                cacheLock.unlock()
                return cached
            }
            cacheLock.unlock()
        }

        let loaded = loadStrings(for: code, in: bundle)
        if bundle === Bundle.main {
            cacheLock.lock()
            tableCache[code] = loaded
            cacheLock.unlock()
        }
        return loaded
    }

    private static func loadStrings(for code: String, in bundle: Bundle) -> [String: String] {
        if let lprojPath = bundle.path(forResource: code, ofType: "lproj"),
           let lprojBundle = Bundle(path: lprojPath),
           let stringsURL = lprojBundle.url(forResource: "Localizable", withExtension: "strings"),
           let dict = NSDictionary(contentsOf: stringsURL) as? [String: String] {
            return dict
        }
        if let url = bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(code).lproj"),
           let dict = NSDictionary(contentsOf: url) as? [String: String] {
            return dict
        }
        // Fallback: parse raw Localizable.xcstrings if bundled uncompiled.
        if let xcURL = bundle.url(forResource: "Localizable", withExtension: "xcstrings"),
           let data = try? Data(contentsOf: xcURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let strings = obj["strings"] as? [String: Any] {
            var map: [String: String] = [:]
            for (key, rawEntry) in strings {
                guard let entry = rawEntry as? [String: Any],
                      let locs = entry["localizations"] as? [String: Any],
                      let lang = locs[code] as? [String: Any],
                      let unit = lang["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String else { continue }
                map[key] = value
            }
            return map
        }
        return [:]
    }
}
