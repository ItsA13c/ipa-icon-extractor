import ImageIO
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var model = ExtractionViewModel()
    @State private var showPicker = false

    private let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.36, green: 0.28, blue: 0.93),
            Color(red: 0.10, green: 0.58, blue: 0.94)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundView.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        content
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 40)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showPicker) {
                DocumentPicker { url in
                    showPicker = false
                    if let url {
                        model.startExtraction(from: url)
                    }
                }
            }
            .alert("Couldn't Extract Icons", isPresented: errorBinding) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { newValue in
                if !newValue { model.errorMessage = nil }
            }
        )
    }

    private var backgroundView: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            RadialGradient(
                colors: [Color.accentColor.opacity(0.20), Color.accentColor.opacity(0.0)],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 460
            )
            RadialGradient(
                colors: [Color(red: 0.10, green: 0.60, blue: 0.95).opacity(0.12), Color.clear],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 380
            )
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(brandGradient)
                    .frame(width: 48, height: 48)
                    .shadow(color: Color.accentColor.opacity(0.30), radius: 10, x: 0, y: 5)
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("IPA Icon Extractor")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Text("Full-quality app icons, saved as PNG")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            idleCard
        case .working(let progress):
            workingCard(progress)
        case .finished:
            if let outcome = model.outcome {
                resultCard(outcome)
            } else {
                idleCard
            }
        }
    }

    private var idleCard: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 122, height: 122)
                Image(systemName: "photo.stack")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.top, 6)

            VStack(spacing: 8) {
                Text("Every icon, at its best resolution")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Pick an .ipa file. The app reads its bundle icons and Assets.car catalog, keeps the highest-resolution rendition of each icon, and exports them as square PNGs.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                showPicker = true
            } label: {
                Label("Choose IPA File", systemImage: "folder.badge.plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            VStack(alignment: .leading, spacing: 9) {
                infoRow(icon: "folder.fill", text: "Saves to Files → On My iPhone → IPA Icon Extractor → <App Name>")
                infoRow(icon: "photo.on.rectangle", text: "Names files icon-1.png, icon-2.png, …")
                infoRow(icon: "sparkles", text: "Includes alternate and appearance icons from Assets.car")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
        .padding(22)
        .background(cardBackground)
    }

    private func workingCard(_ progress: ExtractionProgress) -> some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 112, height: 112)
                ProgressView()
                    .controlSize(.large)
                    .tint(.accentColor)
            }
            .padding(.top, 4)

            VStack(spacing: 6) {
                Text(progress.message)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Keep this app open while the icons are extracted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            ProgressView(value: min(max(progress.fraction, 0), 1))
                .progressViewStyle(.linear)
                .tint(.accentColor)
        }
        .padding(24)
        .background(cardBackground)
    }

    private func resultCard(_ outcome: ExtractionOutcome) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.green.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(outcome.appName)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                    Text("\(outcome.icons.count) full-quality \(outcome.icons.count == 1 ? "icon" : "icons") exported")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            destinationBox(outcome)

            if !outcome.warnings.isEmpty {
                warningsBox(outcome.warnings)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 136), spacing: 14)],
                spacing: 16
            ) {
                ForEach(outcome.icons) { icon in
                    IconResultCard(icon: icon)
                }
            }

            Button {
                showPicker = true
            } label: {
                Label("Extract Another IPA", systemImage: "plus.square.on.square")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(18)
        .background(cardBackground)
    }

    private func destinationBox(_ outcome: ExtractionOutcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Saved in Files", systemImage: "folder.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("On My iPhone → IPA Icon Extractor → \(outcome.appName)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(outcome.icons.map(\.filename).joined(separator: ", "))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
    }

    private func warningsBox(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(warnings, id: \.self) { warning in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
    }

    private func infoRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18, alignment: .center)
                .padding(.top, 1)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .shadow(color: Color.black.opacity(0.07), radius: 18, x: 0, y: 8)
    }
}

private struct IconResultCard: View {
    let icon: ExtractedIcon
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(4)
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                }
            }
            .aspectRatio(1, contentMode: .fit)

            HStack(spacing: 6) {
                Text(icon.filename)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(icon.dimensionsText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Text(icon.source.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                if icon.appearance.caseInsensitiveCompare("Any") != .orderedSame {
                    Text(icon.appearance)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .task(id: icon.url) {
            image = Self.loadThumbnail(at: icon.url)
        }
    }

    private static func loadThumbnail(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
