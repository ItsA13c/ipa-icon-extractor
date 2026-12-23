import Foundation

/// Icon-related entries parsed out of an app's Info.plist.
struct IconReferences {
    /// Asset-catalog / loose-icon names, primary first.
    let iconNames: [String]
    /// CFBundleIconFiles / CFBundleIconFile values, lowercased with extensions removed.
    let fileBases: [String]
    /// Name used for the primary app icon, also used to attach iTunesArtwork to it.
    let primaryName: String

    init(info: [String: Any]) {
        var names: [String] = []
        var namesSeen = Set<String>()
        var alternateKeys: [String] = []
        var alternateKeysSeen = Set<String>()
        var bases: [String] = []
        var basesSeen = Set<String>()

        func addName(_ raw: String) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            if namesSeen.insert(value.lowercased()).inserted {
                names.append(value)
            }
        }

        func addAlternateKey(_ raw: String) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            if alternateKeysSeen.insert(value.lowercased()).inserted {
                alternateKeys.append(value)
            }
        }

        func addBase(_ raw: String) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            let base = IconReferences.stripExtension(value).lowercased()
            guard !base.isEmpty else { return }
            if basesSeen.insert(base).inserted {
                bases.append(base)
            }
        }

        func consumeIconDictionary(_ dictionary: [String: Any]) {
            if let name = dictionary["CFBundleIconName"] as? String {
                addName(name)
            }
            if let file = dictionary["CFBundleIconFile"] as? String {
                addBase(file)
            }
            for (key, value) in dictionary where key.hasPrefix("CFBundleIconFiles") {
                if let string = value as? String {
                    addBase(string)
                } else if let array = value as? [Any] {
                    for item in array {
                        if let string = item as? String { addBase(string) }
                    }
                }
            }
            // Tolerate device-specific dictionaries nested inside icon dictionaries.
            for (_, value) in dictionary {
                if let nested = value as? [String: Any] {
                    consumeIconDictionary(nested)
                } else if let array = value as? [Any] {
                    for item in array {
                        if let nested = item as? [String: Any] { consumeIconDictionary(nested) }
                    }
                }
            }
        }

        func consumeIconContainer(_ container: [String: Any]) {
            if let primary = container["CFBundlePrimaryIcon"] as? [String: Any] {
                consumeIconDictionary(primary)
            }
            if let alternates = container["CFBundleAlternateIcons"] as? [String: Any] {
                for (name, raw) in alternates {
                    addAlternateKey(name)
                    if let dictionary = raw as? [String: Any] {
                        consumeIconDictionary(dictionary)
                    }
                }
            }
            consumeIconDictionary(container)
        }

        let iconsDictionary = info["CFBundleIcons"] as? [String: Any]
        let primaryDictionary = iconsDictionary?["CFBundlePrimaryIcon"] as? [String: Any]
        let padIconsDictionary = info["CFBundleIcons~ipad"] as? [String: Any]
        let padPrimaryDictionary = padIconsDictionary?["CFBundlePrimaryIcon"] as? [String: Any]

        // Resolve the primary icon name explicitly so dictionary iteration order
        // cannot decide which icon is treated as primary.
        var resolvedPrimary: String?
        if let name = (primaryDictionary?["CFBundleIconName"] as? String)?.trimmedNonEmpty {
            resolvedPrimary = name
        }
        if resolvedPrimary == nil, let name = (padPrimaryDictionary?["CFBundleIconName"] as? String)?.trimmedNonEmpty {
            resolvedPrimary = name
        }
        if resolvedPrimary == nil, let name = (info["CFBundleIconName"] as? String)?.trimmedNonEmpty {
            resolvedPrimary = name
        }
        if resolvedPrimary == nil, let files = primaryDictionary?["CFBundleIconFiles"] as? [Any] {
            for item in files {
                guard let raw = (item as? String)?.trimmedNonEmpty else { continue }
                let candidate = IconReferences.stripIconSuffixes(IconReferences.stripExtension(raw))
                if !candidate.isEmpty {
                    resolvedPrimary = candidate
                    break
                }
            }
        }
        if resolvedPrimary == nil, let raw = (primaryDictionary?["CFBundleIconFile"] as? String)?.trimmedNonEmpty {
            let candidate = IconReferences.stripIconSuffixes(IconReferences.stripExtension(raw))
            if !candidate.isEmpty { resolvedPrimary = candidate }
        }

        for key in info.keys.sorted() where key.hasPrefix("CFBundleIcons") {
            if let container = info[key] as? [String: Any] {
                consumeIconContainer(container)
            }
        }
        if let topLevelName = info["CFBundleIconName"] as? String {
            addName(topLevelName)
        }
        if let topLevelFile = info["CFBundleIconFile"] as? String {
            addBase(topLevelFile)
        }
        if let topLevelFiles = info["CFBundleIconFiles"] as? [Any] {
            for item in topLevelFiles {
                if let raw = item as? String { addBase(raw) }
            }
        }
        for key in alternateKeys {
            addName(key)
        }

        if resolvedPrimary == nil { resolvedPrimary = names.first }
        if resolvedPrimary == nil, let firstBase = bases.first {
            let candidate = IconReferences.stripIconSuffixes(firstBase)
            if !candidate.isEmpty { resolvedPrimary = candidate }
        }
        let primary = resolvedPrimary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "AppIcon"

        var orderedNames = [primary]
        var orderedSeen: Set<String> = [primary.lowercased()]
        for name in names {
            if orderedSeen.insert(name.lowercased()).inserted {
                orderedNames.append(name)
            }
        }

        self.iconNames = orderedNames
        self.fileBases = bases
        self.primaryName = primary
    }

    /// Removes one path extension, if present.
    static func stripExtension(_ name: String) -> String {
        let nsName = name as NSString
        guard !nsName.pathExtension.isEmpty else { return name }
        return nsName.deletingPathExtension
    }

    /// Turns names like `AppIcon60x60@3x~ipad` into `AppIcon`, preserving case.
    static func stripIconSuffixes(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = value.firstIndex(where: { $0 == "@" || $0 == "~" }) {
            value = String(value[..<cut])
        }
        let patterns = [
            "\\d+(?:\\.\\d+)?x\\d+(?:\\.\\d+)?$",
            "-\\d+(?:\\.\\d+)?$"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let nsValue = value as NSString
            let range = NSRange(location: 0, length: nsValue.length)
            if let match = regex.firstMatch(in: value, options: [], range: range) {
                value = nsValue.replacingCharacters(in: match.range, with: "")
            }
        }
        while value.hasSuffix("-") || value.hasSuffix("_") {
            value.removeLast()
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `base` equals `prefix` or continues with an icon-filename separator.
    static func boundaryMatches(base: String, prefix: String) -> Bool {
        guard !prefix.isEmpty, base.hasPrefix(prefix) else { return false }
        if base == prefix { return true }
        let next = base[base.index(base.startIndex, offsetBy: prefix.count)]
        return next == "@" || next == "~" || next == "-" || next == "_" || next == "." || next.isNumber
    }
}

extension String {
    var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
