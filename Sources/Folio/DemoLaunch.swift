#if DEBUG
import SwiftUI

/// Launch arguments for capturing the app's screens without clicking through it, for the website and
/// the demo film. Debug builds only. They add to the ones every build reads: `-storageRoot`, `-openBook`,
/// `-studyTab`, `-hubTab` and `-wordsFile`.
enum DemoLaunch {
    private static let defaults = UserDefaults.standard

    /// `-demoChat NO` opens books with the Claude panel closed (it is open by default on the Mac).
    static var showsChat: Bool? { defaults.object(forKey: "demoChat") == nil ? nil : defaults.bool(forKey: "demoChat") }

    /// `-demoReveal YES` shows review cards with their answer.
    static var revealsAnswer: Bool { defaults.bool(forKey: "demoReveal") }

    /// `-demoReview YES` starts a review session on what is due as soon as the hub has loaded.
    @MainActor static func startReviewIfAsked(_ hub: StudyHub) {
        guard defaults.bool(forKey: "demoReview"), !reviewStarted else { return }
        reviewStarted = true
        hub.startReview()
    }
    @MainActor private static var reviewStarted = false

    #if os(macOS)
    /// `-demoWindow 1440x900` sets the main window's size in points, centred on the screen.
    @MainActor static func sizeWindow() {
        guard let spec = defaults.string(forKey: "demoWindow"), let x = spec.firstIndex(of: "x"),
              let w = Double(spec[..<x]), let h = Double(spec[spec.index(after: x)...]) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard let window = NSApp.windows.first(where: { $0.canBecomeMain }), let screen = window.screen ?? NSScreen.main else { return }
            let area = screen.visibleFrame
            window.setFrame(NSRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h), display: true)
        }
    }
    #endif
}
#endif
