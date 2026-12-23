import CoreGraphics
import Foundation
import ImageIO
import XCTest
import ZIPFoundation
@testable import IPAIconExtractor

final class IPAExtractorTests: XCTestCase {
    private enum TestFailure: Error {
        case missingFixture
    }

    private var temporaryDirectories: [URL] = []

    override func tearDownWithError() throws {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
        try super.tearDownWithError()
    }

    // MARK: - Fixture catalog + bundle extraction

    func testExtractsFullQualityIconsFromCatalogAndBundle() throws {
        let ipaURL = try fixtureIPAURL()
        let documentsURL = try makeTemporaryDirectory("documents")

        let outcome = try IPAExtractor.extract(ipaURL: ipaURL, documentsURL: documentsURL)

        XCTAssertEqual(outcome.appName, "Test App")
        XCTAssertEqual(outcome.bundleIdentifier, "com.example.ipaiconextractor.fixture")
        XCTAssertEqual(outcome.outputFolder.lastPathComponent, "Test App")
        XCTAssertEqual(
            outcome.outputFolder.deletingLastPathComponent().standardizedFileURL.path,
            documentsURL.standardizedFileURL.path
        )
        XCTAssertTrue(outcome.warnings.isEmpty, "Unexpected warnings: \(outcome.warnings)")
        XCTAssertEqual(
            outcome.icons.count,
            2,
            "Expected primary + alternate icons only; got \(outcome.icons.map { "\($0.logicalName) \($0.dimensionsText) \($0.source.rawValue)" }); warnings: \(outcome.warnings)"
        )

        XCTAssertEqual(outcome.icons.map(\.filename), ["icon-1.png", "icon-2.png"])
        let primary = try XCTUnwrap(outcome.icons.first)
        let alternate = try XCTUnwrap(outcome.icons.dropFirst().first)

        XCTAssertEqual(primary.logicalName, "TestAppIcon")
        XCTAssertEqual(primary.appearance, "Any")
        XCTAssertEqual(primary.width, 1024)
        XCTAssertEqual(primary.height, 1024)
        XCTAssertEqual(primary.source, .assetCatalog)

        XCTAssertEqual(alternate.logicalName, "TestAltIcon")
        XCTAssertEqual(alternate.appearance, "Any")
        XCTAssertEqual(alternate.width, 180)
        XCTAssertEqual(alternate.height, 180)
        XCTAssertEqual(alternate.source, .assetCatalog)

        let files = try FileManager.default.contentsOfDirectory(atPath: outcome.outputFolder.path).sorted()
        XCTAssertEqual(files, ["icon-1.png", "icon-2.png"])

        var pixelHashes = Set<String>()
        for icon in outcome.icons {
            let data = try Data(contentsOf: icon.url)
            XCTAssertTrue(ImageUtilities.isPNG(data), "\(icon.filename) is not a PNG")
            let image = try XCTUnwrap(ImageUtilities.decodeCGImage(from: data), "\(icon.filename) could not be decoded")
            XCTAssertEqual(image.width, icon.width)
            XCTAssertEqual(image.height, icon.height)
            let hash = try XCTUnwrap(ImageUtilities.pixelHash(of: image))
            XCTAssertTrue(pixelHashes.insert(hash).inserted, "Exported icons should not contain pixel duplicates")
        }

        let thumbnails = try outcome.icons.map { icon -> String in
            let data = try Data(contentsOf: icon.url)
            return Self.averageRGBAHex(of: try XCTUnwrap(ImageUtilities.decodeCGImage(from: data)))
        }
        XCTAssertNotEqual(thumbnails[0], thumbnails[1], "Primary and alternate artwork should be visually distinct")
    }

    // MARK: - Loose bundle icons without Assets.car

    func testLooseIconsPickHighestResolutionAndIgnoreUnrelatedImages() throws {
        let primaryInfo: [String: Any] = [
            "CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76"],
            "CFBundleIconName": "AppIcon"
        ]
        let beachInfo: [String: Any] = [
            "CFBundleIconFiles": ["Beach60x60"],
            "CFBundleIconName": "Beach"
        ]
        let iconsInfo: [String: Any] = [
            "CFBundlePrimaryIcon": primaryInfo,
            "CFBundleAlternateIcons": ["Beach": beachInfo]
        ]
        let info: [String: Any] = [
            "CFBundleDisplayName": "Loose App",
            "CFBundleName": "LooseApp",
            "CFBundleIdentifier": "com.example.loose",
            "CFBundleIcons": iconsInfo
        ]

        let red120 = try makeSolidPNG(width: 120, height: 120, red: 0.90, green: 0.10, blue: 0.10)
        let blue180 = try makeSolidPNG(width: 180, height: 180, red: 0.10, green: 0.20, blue: 0.90)
        let green152 = try makeSolidPNG(width: 152, height: 152, red: 0.10, green: 0.80, blue: 0.20)
        let yellow120 = try makeSolidPNG(width: 120, height: 120, red: 0.90, green: 0.80, blue: 0.10)
        let magenta180 = try makeSolidPNG(width: 180, height: 180, red: 0.80, green: 0.10, blue: 0.70)
        let splash1024 = try makeSolidPNG(width: 1024, height: 1024, red: 0.10, green: 0.70, blue: 0.80)

        let ipaURL = try makeIPA(named: "LooseApp", entries: [
            ("Payload/Loose.app/Info.plist", try plistData(info)),
            ("Payload/Loose.app/AppIcon60x60@2x.png", red120),
            ("Payload/Loose.app/AppIcon60x60@3x.png", blue180),
            ("Payload/Loose.app/AppIcon76x76@2x~ipad.png", green152),
            ("Payload/Loose.app/Beach60x60@2x.png", yellow120),
            ("Payload/Loose.app/Beach60x60@3x.png", magenta180),
            ("Payload/Loose.app/Splash.png", splash1024)
        ])
        let documentsURL = try makeTemporaryDirectory("documents")

        var lastProgress: ExtractionProgress?
        let outcome = try IPAExtractor.extract(ipaURL: ipaURL, documentsURL: documentsURL) { progress in
            lastProgress = progress
        }

        XCTAssertEqual(outcome.icons.count, 2)
        XCTAssertEqual(outcome.icons.map(\.filename), ["icon-1.png", "icon-2.png"])
        XCTAssertEqual(outcome.icons.map(\.logicalName), ["AppIcon", "Beach"])
        XCTAssertEqual(outcome.icons.map(\.width), [180, 180])
        XCTAssertEqual(outcome.icons.map(\.height), [180, 180])
        XCTAssertEqual(outcome.icons.map(\.source), [.bundle, .bundle])
        XCTAssertEqual(outcome.icons.map(\.appearance), ["Any", "Any"])
        XCTAssertTrue(outcome.warnings.isEmpty, "Unexpected warnings: \(outcome.warnings)")

        // Loose PNGs are preserved byte-for-byte, so these checks prove the
        // 3x artwork was chosen over the 2x, iPad, and unrelated 1024px images.
        XCTAssertEqual(try Data(contentsOf: outcome.icons[0].url), blue180)
        XCTAssertEqual(try Data(contentsOf: outcome.icons[1].url), magenta180)
        XCTAssertEqual(lastProgress?.fraction, 1.0)
    }

    // MARK: - Destination folder behavior

    func testReplacesOldGeneratedIconsAndSanitizesFolderName() throws {
        let primaryInfo: [String: Any] = [
            "CFBundleIconFiles": ["AppIcon60x60"],
            "CFBundleIconName": "AppIcon"
        ]
        let info: [String: Any] = [
            "CFBundleDisplayName": "Bad/Name: ..?",
            "CFBundleIdentifier": "com.example.sanitize",
            "CFBundleIcons": ["CFBundlePrimaryIcon": primaryInfo]
        ]
        let icon = try makeSolidPNG(width: 180, height: 180, red: 0.25, green: 0.45, blue: 0.85)
        let ipaURL = try makeIPA(named: "Sanitize", entries: [
            ("Payload/Sanitize.app/Info.plist", try plistData(info)),
            ("Payload/Sanitize.app/AppIcon60x60@3x.png", icon)
        ])
        let documentsURL = try makeTemporaryDirectory("documents")
        let folder = documentsURL.appendingPathComponent("Bad Name", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: folder.appendingPathComponent("icon-7.png"))
        try Data("keep".utf8).write(to: folder.appendingPathComponent("keep.txt"))

        let outcome = try IPAExtractor.extract(ipaURL: ipaURL, documentsURL: documentsURL)

        XCTAssertEqual(outcome.appName, "Bad Name")
        XCTAssertEqual(outcome.outputFolder.lastPathComponent, "Bad Name")
        XCTAssertTrue(
            outcome.outputFolder.standardizedFileURL.path.hasPrefix(documentsURL.standardizedFileURL.path + "/"),
            "Output folder escaped Documents"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("icon-7.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("keep.txt").path))
        XCTAssertEqual(outcome.icons.map(\.filename), ["icon-1.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("icon-1.png").path))

        XCTAssertEqual(IPAExtractor.sanitizeFolderName("  My/App: Name?  "), "My App Name")
        XCTAssertEqual(IPAExtractor.sanitizeFolderName(".."), "App")
        XCTAssertEqual(IPAExtractor.sanitizeFolderName(""), "App")
        XCTAssertFalse(IPAExtractor.sanitizeFolderName("../../Evil").contains("/"))
        XCTAssertFalse(IPAExtractor.sanitizeFolderName("../../Evil").contains(".."))
    }

    func testThrowsWhenNoIconsExist() throws {
        let info: [String: Any] = [
            "CFBundleDisplayName": "Empty App",
            "CFBundleIdentifier": "com.example.empty"
        ]
        let splash = try makeSolidPNG(width: 1024, height: 1024, red: 0.1, green: 0.7, blue: 0.8)
        let ipaURL = try makeIPA(named: "Empty", entries: [
            ("Payload/Empty.app/Info.plist", try plistData(info)),
            ("Payload/Empty.app/Splash.png", splash)
        ])
        let documentsURL = try makeTemporaryDirectory("documents")

        XCTAssertThrowsError(try IPAExtractor.extract(ipaURL: ipaURL, documentsURL: documentsURL)) { error in
            XCTAssertEqual(error as? ExtractionError, .noIconsFound)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: documentsURL.appendingPathComponent("Empty App").path),
            "A failed extraction must not leave an output folder behind"
        )
    }

    // MARK: - Helpers

    private func fixtureIPAURL() throws -> URL {
        let bundle = Bundle(for: type(of: self))
        let candidates = [
            bundle.url(forResource: "TestFixture", withExtension: "ipa", subdirectory: "Fixtures"),
            bundle.url(forResource: "TestFixture", withExtension: "ipa")
        ].compactMap { $0 }
        guard let url = candidates.first else {
            XCTFail("TestFixture.ipa is missing. Run scripts/make-test-fixture.sh before testing.")
            throw TestFailure.missingFixture
        }
        return url
    }

    private func makeTemporaryDirectory(_ label: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAIconExtractorTests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func plistData(_ dictionary: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
    }

    private func makeIPA(named name: String, entries: [(path: String, data: Data)]) throws -> URL {
        let directory = try makeTemporaryDirectory("ipa")
        let url = directory.appendingPathComponent("\(name).ipa")
        let archive = try Archive(url: url, accessMode: .create)
        for entry in entries {
            let bytes = entry.data
            try archive.addEntry(
                with: entry.path,
                type: .file,
                uncompressedSize: Int64(bytes.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                return bytes.subdata(in: start..<(start + size))
            }
        }
        return url
    }

    private func makeSolidPNG(
        width: Int,
        height: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(ImageUtilities.encodePNG(image))
    }

    private static func averageRGBAHex(of image: CGImage) -> String {
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        pixel.withUnsafeMutableBytes { rawBuffer in
            guard let context = CGContext(
                data: rawBuffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel.map { String(format: "%02x", $0) }.joined()
    }
}
