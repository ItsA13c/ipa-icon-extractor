import CoreGraphics
import Foundation
import ZIPFoundation

struct IPAExtractor {
    typealias ProgressHandler = (ExtractionProgress) -> Void

    private static let maxInfoBytes: UInt64 = 32 * 1024 * 1024
    private static let maxIconBytes: UInt64 = 64 * 1024 * 1024
    private static let maxCatalogBytes: UInt64 = 1024 * 1024 * 1024
    private static let minimumIconDimension = 60
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif"]

    static func extract(
        ipaURL: URL,
        documentsURL: URL,
        progress: @escaping ProgressHandler = { _ in }
    ) throws -> ExtractionOutcome {
        progress(ExtractionProgress(fraction: 0.02, message: "Opening IPA…"))

        let archive: Archive
        do {
            archive = try Archive(url: ipaURL, accessMode: .read)
        } catch {
            throw ExtractionError.unreadableArchive(error.localizedDescription)
        }

        var entries: [NormalizedEntry] = []
        for entry in archive {
            entries.append(NormalizedEntry(path: normalize(entry.path), entry: entry))
        }
        guard !entries.isEmpty else {
            throw ExtractionError.unreadableArchive("The archive contains no entries.")
        }

        progress(ExtractionProgress(fraction: 0.08, message: "Locating the app bundle…"))
        guard let bundle = locateAppBundle(in: entries) else {
            throw ExtractionError.appBundleNotFound
        }

        guard bundle.infoEntry.uncompressedSize <= maxInfoBytes else {
            throw ExtractionError.unreadableInfoPlist
        }
        let infoData: Data
        do {
            infoData = try readEntry(bundle.infoEntry, from: archive)
        } catch {
            throw ExtractionError.unreadableInfoPlist
        }
        guard
            let propertyList = try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil),
            let info = propertyList as? [String: Any]
        else {
            throw ExtractionError.unreadableInfoPlist
        }

        progress(ExtractionProgress(fraction: 0.15, message: "Reading Info.plist…"))
        let references = IconReferences(info: info)
        let rawDisplayName = (info["CFBundleDisplayName"] as? String)?.trimmedNonEmpty
            ?? (info["CFBundleName"] as? String)?.trimmedNonEmpty
            ?? baseBundleName(bundle.folderName)
        let folderName = sanitizeFolderName(rawDisplayName)
        let bundleIdentifier = (info["CFBundleIdentifier"] as? String)?.trimmedNonEmpty

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAIconExtractor-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        } catch {
            throw ExtractionError.exportFailed("Could not create a temporary folder.")
        }
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        var candidates: [IconCandidate] = []
        var warnings: [String] = []

        // MARK: Loose icons in the app bundle root

        progress(ExtractionProgress(fraction: 0.25, message: "Reading bundle icons…"))
        let topLevelImages = entries.filter { item in
            guard item.entry.type == .file,
                  let name = topLevelName(of: item.path, in: bundle.rootPath) else {
                return false
            }
            let ext = (name as NSString).pathExtension.lowercased()
            return imageExtensions.contains(ext) && shouldTreatAsBundleIcon(fileName: name, references: references)
        }
        for item in topLevelImages {
            guard let name = topLevelName(of: item.path, in: bundle.rootPath) else { continue }
            guard item.entry.uncompressedSize <= maxIconBytes else {
                warnings.append("Skipped \(name) because it is unusually large.")
                continue
            }
            do {
                let data = try readEntry(item.entry, from: archive)
                let family = looseFamilyName(for: name, references: references)
                if let candidate = makeCandidate(
                    data: data,
                    logicalName: family,
                    appearance: "Any",
                    source: .bundle,
                    sourceName: name,
                    priority: 1
                ) {
                    candidates.append(candidate)
                }
            } catch {
                warnings.append("Skipped \(name): \(error.localizedDescription)")
            }
        }

        // MARK: iTunesArtwork at the archive root

        let artworkEntries = entries.filter { item in
            guard item.entry.type == .file, !item.path.contains("/") else { return false }
            return item.path.lowercased().hasPrefix("itunesartwork")
        }
        for item in artworkEntries {
            guard item.entry.uncompressedSize <= maxIconBytes else { continue }
            do {
                let data = try readEntry(item.entry, from: archive)
                if let candidate = makeCandidate(
                    data: data,
                    logicalName: references.primaryName,
                    appearance: "Any",
                    source: .artwork,
                    sourceName: item.path,
                    priority: 2
                ) {
                    candidates.append(candidate)
                }
            } catch {
                warnings.append("Skipped \(item.path): \(error.localizedDescription)")
            }
        }

        // MARK: App icons inside Assets.car

        let catalogEntry = entries.first { item in
            guard item.entry.type == .file,
                  let name = topLevelName(of: item.path, in: bundle.rootPath) else {
                return false
            }
            return name.lowercased() == "assets.car"
        }

        if let catalogEntry {
            progress(ExtractionProgress(fraction: 0.42, message: "Opening Assets.car…"))
            guard catalogEntry.entry.uncompressedSize <= maxCatalogBytes else {
                warnings.append("Assets.car was skipped because it is unexpectedly large.")
                return try finish(
                    candidates: candidates,
                    warnings: warnings,
                    references: references,
                    folderName: folderName,
                    bundleIdentifier: bundleIdentifier,
                    documentsURL: documentsURL,
                    progress: progress
                )
            }
            let catalogURL = temporaryDirectory.appendingPathComponent("Assets.car")
            do {
                _ = try archive.extract(catalogEntry.entry, to: catalogURL)
                progress(ExtractionProgress(fraction: 0.55, message: "Extracting icons from Assets.car…"))
                var catalogCandidates = 0
                do {
                    let catalogIcons = try IPACarCatalog.iconImages(
                        fromCatalogAt: catalogURL,
                        iconNames: Set(references.iconNames)
                    )
                    for carIcon in catalogIcons {
                        let appearance = normalizedAppearance(
                            carIcon.appearance,
                            identifier: carIcon.appearanceIdentifier
                        )
                        if let candidate = makeCandidate(
                            data: carIcon.pngData,
                            logicalName: carIcon.name,
                            appearance: appearance,
                            source: .assetCatalog,
                            sourceName: "Assets.car/\(carIcon.name)",
                            priority: 3
                        ) {
                            candidates.append(candidate)
                            catalogCandidates += 1
                        }
                    }
                } catch {
                    warnings.append("Assets.car could not be read: \(error.localizedDescription)")
                }
                if catalogCandidates == 0 && warnings.isEmpty {
                    warnings.append("No app icon renditions could be extracted from Assets.car.")
                }
            } catch {
                warnings.append("Assets.car could not be unpacked: \(error.localizedDescription)")
            }
        }

        return try finish(
            candidates: candidates,
            warnings: warnings,
            references: references,
            folderName: folderName,
            bundleIdentifier: bundleIdentifier,
            documentsURL: documentsURL,
            progress: progress
        )
    }

    // MARK: - Candidate selection and export

    private struct IconCandidate {
        let logicalName: String
        let appearance: String
        let width: Int
        let height: Int
        let source: IconSource
        let sourceName: String
        let pngData: Data
        let pixelHash: String
        let priority: Int

        var pixelCount: Int { width * height }
        var bucketKey: String { "\(logicalName.lowercased())|\(appearance.lowercased())" }
    }

    private static func finish(
        candidates: [IconCandidate],
        warnings: [String],
        references: IconReferences,
        folderName: String,
        bundleIdentifier: String?,
        documentsURL: URL,
        progress: @escaping ProgressHandler
    ) throws -> ExtractionOutcome {
        progress(ExtractionProgress(fraction: 0.84, message: "Choosing full-quality icons…"))

        var bestByBucket: [String: IconCandidate] = [:]
        for candidate in candidates {
            if let existing = bestByBucket[candidate.bucketKey] {
                if isHigherQuality(candidate, than: existing) {
                    bestByBucket[candidate.bucketKey] = candidate
                }
            } else {
                bestByBucket[candidate.bucketKey] = candidate
            }
        }

        let primaryKey = references.primaryName.lowercased()
        let ordered = bestByBucket.values.sorted { lhs, rhs in
            let lhsPrimary = lhs.logicalName.lowercased() == primaryKey
            let rhsPrimary = rhs.logicalName.lowercased() == primaryKey
            if lhsPrimary != rhsPrimary { return lhsPrimary }

            let nameOrder = lhs.logicalName.localizedCaseInsensitiveCompare(rhs.logicalName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }

            let lhsRank = appearanceRank(lhs.appearance)
            let rhsRank = appearanceRank(rhs.appearance)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.appearance != rhs.appearance { return lhs.appearance < rhs.appearance }

            if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount > rhs.pixelCount }
            return lhs.sourceName < rhs.sourceName
        }

        // Different lookup names can point at identical artwork; keep the first only.
        var seenPixelHashes = Set<String>()
        var finalists: [IconCandidate] = []
        for candidate in ordered where seenPixelHashes.insert(candidate.pixelHash).inserted {
            finalists.append(candidate)
        }
        guard !finalists.isEmpty else {
            throw ExtractionError.noIconsFound
        }

        progress(ExtractionProgress(fraction: 0.9, message: "Saving PNGs…"))
        let outputFolder = documentsURL.appendingPathComponent(folderName, isDirectory: true)
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: outputFolder, withIntermediateDirectories: true)
            let existingFiles = try fileManager.contentsOfDirectory(
                at: outputFolder,
                includingPropertiesForKeys: nil,
                options: []
            )
            for fileURL in existingFiles where isGeneratedIconFile(fileURL.lastPathComponent) {
                try fileManager.removeItem(at: fileURL)
            }

            var exportedIcons: [ExtractedIcon] = []
            for (index, candidate) in finalists.enumerated() {
                let number = index + 1
                let filename = "icon-\(number).png"
                let destinationURL = outputFolder.appendingPathComponent(filename, isDirectory: false)
                try candidate.pngData.write(to: destinationURL, options: .atomic)
                exportedIcons.append(
                    ExtractedIcon(
                        id: number,
                        filename: filename,
                        url: destinationURL,
                        width: candidate.width,
                        height: candidate.height,
                        source: candidate.source,
                        logicalName: candidate.logicalName,
                        appearance: candidate.appearance
                    )
                )
            }

            progress(ExtractionProgress(fraction: 1.0, message: "Done"))
            return ExtractionOutcome(
                appName: folderName,
                bundleIdentifier: bundleIdentifier,
                outputFolder: outputFolder,
                icons: exportedIcons,
                warnings: warnings
            )
        } catch {
            throw ExtractionError.exportFailed(error.localizedDescription)
        }
    }

    private static func makeCandidate(
        data: Data,
        logicalName: String,
        appearance: String,
        source: IconSource,
        sourceName: String,
        priority: Int
    ) -> IconCandidate? {
        guard let image = ImageUtilities.decodeCGImage(from: data) else { return nil }
        let width = image.width
        let height = image.height
        guard min(width, height) >= minimumIconDimension else { return nil }
        guard let pixelHash = ImageUtilities.pixelHash(of: image) else { return nil }

        let pngData: Data
        if ImageUtilities.isPNG(data) {
            pngData = data
        } else if let encoded = ImageUtilities.encodePNG(image) {
            pngData = encoded
        } else {
            return nil
        }

        return IconCandidate(
            logicalName: logicalName,
            appearance: appearance,
            width: width,
            height: height,
            source: source,
            sourceName: sourceName,
            pngData: pngData,
            pixelHash: pixelHash,
            priority: priority
        )
    }

    private static func isHigherQuality(_ lhs: IconCandidate, than rhs: IconCandidate) -> Bool {
        if lhs.pixelCount != rhs.pixelCount { return lhs.pixelCount > rhs.pixelCount }
        if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
        if lhs.width != rhs.width { return lhs.width > rhs.width }
        if lhs.pngData.count != rhs.pngData.count { return lhs.pngData.count > rhs.pngData.count }
        return lhs.sourceName < rhs.sourceName
    }

    private static func appearanceRank(_ appearance: String) -> Int {
        if appearance.caseInsensitiveCompare("Any") == .orderedSame { return 0 }
        let lower = appearance.lowercased()
        if lower.contains("dark") { return 1 }
        if lower.contains("tint") { return 2 }
        return 3
    }

    private static func normalizedAppearance(_ raw: String, identifier: Int) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["UIAppearanceName", "CUIAppearanceName", "UIAppearance", "CUIAppearance"] where cleaned.hasPrefix(prefix) {
            cleaned.removeFirst(prefix.count)
        }
        let neutral = cleaned.isEmpty
            || cleaned.caseInsensitiveCompare("Any") == .orderedSame
            || cleaned.caseInsensitiveCompare("None") == .orderedSame
            || cleaned.caseInsensitiveCompare("Default") == .orderedSame
        if neutral {
            return identifier == 0 ? "Any" : "Appearance \(identifier)"
        }
        return identifier == 0 ? cleaned : "\(cleaned) \(identifier)"
    }

    // MARK: - Archive helpers

    private struct NormalizedEntry {
        let path: String
        let entry: Entry
    }

    private struct AppBundleLocation {
        let rootPath: String
        let folderName: String
        let infoEntry: Entry
    }

    private static func normalize(_ path: String) -> String {
        var value = path.replacingOccurrences(of: "\\", with: "/")
        while value.hasPrefix("./") { value.removeFirst(2) }
        while value.hasPrefix("/") { value.removeFirst() }
        return value
    }

    private static func locateAppBundle(in entries: [NormalizedEntry]) -> AppBundleLocation? {
        let candidates = entries.filter { item in
            guard item.entry.type == .file else { return false }
            let components = item.path.split(separator: "/", omittingEmptySubsequences: true)
            guard components.count == 3 else { return false }
            return components[0].lowercased() == "payload"
                && components[1].lowercased().hasSuffix(".app")
                && components[2].lowercased() == "info.plist"
        }
        guard let chosen = candidates.sorted(by: { $0.path.count < $1.path.count }).first else {
            return nil
        }
        let components = chosen.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count == 3 else { return nil }
        return AppBundleLocation(
            rootPath: "\(components[0])/\(components[1])/",
            folderName: components[1],
            infoEntry: chosen.entry
        )
    }

    private static func topLevelName(of path: String, in rootPath: String) -> String? {
        guard path.hasPrefix(rootPath) else { return nil }
        let remainder = String(path.dropFirst(rootPath.count))
        guard !remainder.isEmpty, !remainder.contains("/") else { return nil }
        return remainder
    }

    private static func readEntry(_ entry: Entry, from archive: Archive) throws -> Data {
        var data = Data()
        if entry.uncompressedSize > 0, entry.uncompressedSize <= UInt64(Int.max) {
            data.reserveCapacity(Int(entry.uncompressedSize))
        }
        _ = try archive.extract(entry, bufferSize: 64 * 1024, skipCRC32: false) { chunk in
            data.append(chunk)
        }
        return data
    }

    // MARK: - Name matching

    /// Whether a root-level image is referenced by Info.plist or clearly named like an app icon.
    private static func shouldTreatAsBundleIcon(fileName: String, references: IconReferences) -> Bool {
        let base = IconReferences.stripExtension(fileName).lowercased()
        guard !base.isEmpty else { return false }
        if base.hasPrefix("appicon") { return true }

        for name in references.iconNames {
            if IconReferences.boundaryMatches(base: base, prefix: name.lowercased()) {
                return true
            }
        }
        for baseReference in references.fileBases {
            if IconReferences.boundaryMatches(base: base, prefix: baseReference) {
                return true
            }
        }
        return false
    }

    /// Groups size/scale/idiom variants of one loose icon under a single family name.
    private static func looseFamilyName(for fileName: String, references: IconReferences) -> String {
        let base = IconReferences.stripExtension(fileName).lowercased()

        let names = references.iconNames.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        for name in names where IconReferences.boundaryMatches(base: base, prefix: name.lowercased()) {
            return name
        }

        if IconReferences.boundaryMatches(base: base, prefix: "appicon") {
            return "AppIcon"
        }

        for baseReference in references.fileBases.sorted(by: { $0.count > $1.count }) {
            if IconReferences.boundaryMatches(base: base, prefix: baseReference) {
                let stripped = IconReferences.stripIconSuffixes(baseReference)
                if !stripped.isEmpty { return stripped }
                return baseReference
            }
        }

        let stripped = IconReferences.stripIconSuffixes(base)
        return stripped.isEmpty ? base : stripped
    }

    // MARK: - Naming and sanitizing

    private static func baseBundleName(_ folderName: String) -> String {
        if folderName.lowercased().hasSuffix(".app") {
            return String(folderName.dropLast(4))
        }
        return folderName
    }

    static func sanitizeFolderName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
            .union(.newlines)
        var cleaned = ""
        var lastWasSpace = false

        for scalar in trimmed.unicodeScalars {
            if illegal.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                if !lastWasSpace {
                    cleaned.append(" ")
                    lastWasSpace = true
                }
            } else {
                cleaned.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
        }

        let edgeTrim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "."))
        cleaned = cleaned.trimmingCharacters(in: edgeTrim)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            cleaned = "App"
        }
        if cleaned.count > 80 {
            cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: edgeTrim)
        }
        return cleaned.isEmpty ? "App" : cleaned
    }

    static func isGeneratedIconFile(_ name: String) -> Bool {
        guard name.hasPrefix("icon-"), name.hasSuffix(".png") else { return false }
        let digits = name.dropFirst("icon-".count).dropLast(".png".count)
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }
}
