import Foundation

enum IconSource: String, Hashable {
    case assetCatalog = "Assets.car"
    case bundle = "Bundle"
    case artwork = "iTunesArtwork"
}

struct ExtractedIcon: Identifiable, Hashable {
    let id: Int
    let filename: String
    let url: URL
    let width: Int
    let height: Int
    let source: IconSource
    let logicalName: String
    let appearance: String

    var pixelCount: Int { width * height }
    var dimensionsText: String { "\(width) × \(height)" }
}

struct ExtractionOutcome {
    let appName: String
    let bundleIdentifier: String?
    let outputFolder: URL
    let icons: [ExtractedIcon]
    let warnings: [String]
}

struct ExtractionProgress: Equatable {
    let fraction: Double
    let message: String
}

enum ExtractionError: LocalizedError, Equatable {
    case unreadableArchive(String)
    case appBundleNotFound
    case unreadableInfoPlist
    case noIconsFound
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive(let reason):
            return "This file isn't a readable IPA archive. \(reason)"
        case .appBundleNotFound:
            return "No Payload/<App>.app/Info.plist was found inside this IPA."
        case .unreadableInfoPlist:
            return "The app's Info.plist could not be parsed."
        case .noIconsFound:
            return "No full-quality app icons were found in this IPA."
        case .exportFailed(let reason):
            return "The icons were extracted but could not be saved. \(reason)"
        }
    }
}
