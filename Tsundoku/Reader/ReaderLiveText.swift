import UIKit
import VisionKit

/// Live Text for image pages. It is off by default for every reader session,
/// and the system text interaction is attached only while it is on, so the
/// reader's tap, zoom, and page-turn gestures are unchanged otherwise.
@MainActor
enum ReaderLiveText {
    static var isSupported: Bool { ImageAnalyzer.isSupported }

    static let analyzer = ImageAnalyzer()

    /// The configuration is not Sendable, so it is created in the same
    /// nonisolated context that hands it to the analyzer.
    nonisolated static func analyze(_ image: UIImage, using analyzer: ImageAnalyzer) async throws -> ImageAnalysis {
        try await analyzer.analyze(image, configuration: ImageAnalyzer.Configuration([.text]))
    }
    static let interactionTypes: ImageAnalysisInteraction.InteractionTypes = [.textSelection, .dataDetectors]
}

enum ReaderLiveTextTouchPolicy {
    /// While Live Text is on, touches on recognized text (or any touch while a
    /// selection exists) belong to the system interaction, not page turns.
    static func interactionOwnsTouch(
        isActive: Bool,
        hasActiveSelection: Bool,
        hitsInteractiveItem: Bool
    ) -> Bool {
        isActive && (hasActiveSelection || hitsInteractiveItem)
    }
}
