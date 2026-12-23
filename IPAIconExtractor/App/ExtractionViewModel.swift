import Combine
import Foundation
import UIKit

@MainActor
final class ExtractionViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working(ExtractionProgress)
        case finished
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var outcome: ExtractionOutcome?
    @Published var errorMessage: String?

    private var workTask: Task<Void, Never>?

    func startExtraction(from url: URL) {
        workTask?.cancel()
        outcome = nil
        errorMessage = nil
        phase = .working(ExtractionProgress(fraction: 0.02, message: "Opening IPA…"))

        guard let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            phase = .idle
            errorMessage = "The app's Documents folder is unavailable."
            return
        }

        workTask = Task { [weak self] in
            let result: Result<ExtractionOutcome, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let outcome = try IPAExtractor.extract(ipaURL: url, documentsURL: documentsURL) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, case .working = self.phase else { return }
                            self.phase = .working(progress)
                        }
                    }
                    return .success(outcome)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, !Task.isCancelled else { return }
            self.removeTemporaryCopyIfNeeded(at: url)

            switch result {
            case .success(let outcome):
                self.outcome = outcome
                self.phase = .finished
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .failure(let error):
                self.phase = .idle
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func removeTemporaryCopyIfNeeded(at url: URL) {
        let standardized = url.standardizedFileURL.path
        let temporaryPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if standardized.hasPrefix(temporaryPath) || standardized.contains("/Inbox/") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
