import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Counts time spent reading and shares it with Moto through the App Group, so Moto can check a
/// reading habit. Only seconds per hour are shared, nothing about which book or what was read.
///
/// Time counts while a book is open, the app is in front, and the reader moved within the last
/// few minutes (a page turn, a scroll, or Listen playing). A book left open on the table stops
/// counting after `idleCutoff`.
@MainActor
final class ReadingLog {
    static let shared = ReadingLog()

    /// Contract with Moto (`CrossAppData.swift` there). Bump `version` on any breaking change.
    static let suiteName = "group.com.railssquad.shared"
    static let key = "readingHistory"
    static let version = 1

    private let tick: TimeInterval = 20
    private let idleCutoff: TimeInterval = 5 * 60
    private let keepDays = 60

    private let defaults = UserDefaults(suiteName: ReadingLog.suiteName)
    private var hours: [String: Double] = [:]
    private var timer: Timer?
    private var lastTick = Date()
    private var lastActivity = Date.distantPast
    private var lastSeenUpdate: Date?
    private var lastBookID: String?
    private var dirty = false

    private struct History: Codable {
        let version: Int
        /// Local hour ("yyyy-MM-dd'T'HH") → seconds read in it. Hours let Moto apply its own
        /// day rollover instead of ours.
        let hours: [String: Double]
        let updatedAt: Date
    }

    private static let hourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH"
        return f
    }()

    func start() {
        guard timer == nil, let defaults else { return }
        if let data = defaults.data(forKey: Self.key),
           let history = try? JSONDecoder().decode(History.self, from: data),
           history.version == Self.version {
            hours = history.hours
        }
        lastTick = Date()
        timer = Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { _ in
            MainActor.assumeIsolated { ReadingLog.shared.step() }
        }
        timer?.tolerance = 5
        #if os(macOS)
        let resign = NSApplication.willResignActiveNotification
        #else
        let resign = UIApplication.willResignActiveNotification
        #endif
        NotificationCenter.default.addObserver(forName: resign, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                ReadingLog.shared.step()
                ReadingLog.shared.flush()
            }
        }
    }

    private var appIsActive: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    private func step() {
        let now = Date()
        // A long gap means the timer was suspended (sleep, background): never count it.
        let elapsed = min(now.timeIntervalSince(lastTick), tick * 1.5)
        lastTick = now

        guard let reader = AppModel.shared.reader else {
            lastBookID = nil
            return
        }
        // Opening a book, saving a new position, or listening counts as reading activity.
        if reader.bookID != lastBookID {
            lastBookID = reader.bookID
            lastSeenUpdate = reader.record.updatedAt
            lastActivity = now
        } else if reader.record.updatedAt != lastSeenUpdate {
            lastSeenUpdate = reader.record.updatedAt
            lastActivity = now
        }
        if reader.listen.isActive { lastActivity = now }

        guard appIsActive || reader.listen.isActive,
              now.timeIntervalSince(lastActivity) <= idleCutoff,
              elapsed > 0 else { return }
        let hour = Self.hourFormatter.string(from: now)
        hours[hour, default: 0] += elapsed
        dirty = true
        flush()
    }

    private func flush() {
        guard dirty, let defaults else { return }
        dirty = false
        let cutoff = Self.hourFormatter.string(from: Date().addingTimeInterval(-Double(keepDays) * 86_400))
        hours = hours.filter { $0.key >= cutoff }
        let history = History(version: Self.version, hours: hours, updatedAt: Date())
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
