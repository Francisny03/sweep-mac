import Foundation
import AppKit
import UserNotifications

/// A simple countdown that lives as long as the app, so it keeps running when the menu bar panel closes.
@MainActor @Observable
final class FocusTimer {
    static let presets = [5, 15, 25]
    /// Last custom length, kept between launches.
    var customMinutes: Int = max(5, UserDefaults.standard.integer(forKey: "timerCustomMinutes") == 0 ? 60 : UserDefaults.standard.integer(forKey: "timerCustomMinutes")) {
        didSet { UserDefaults.standard.set(customMinutes, forKey: "timerCustomMinutes") }
    }

    /// "90" → 90, "1h30" / "1h 30" / "1:30" → 90, "2h" → 120, "45m" → 45. Between 1 minute and 10 hours.
    static func parseMinutes(_ text: String) -> Int? {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "min", with: "m")
        guard !t.isEmpty else { return nil }
        var minutes: Int?
        if let n = Int(t) {
            minutes = n
        } else if t.hasSuffix("m"), let n = Int(t.dropLast()) {
            minutes = n
        } else if let sep = t.firstIndex(where: { $0 == "h" || $0 == ":" }) {
            let h = Int(t[..<sep])
            var rest = String(t[t.index(after: sep)...])
            if rest.hasSuffix("m") { rest.removeLast() }
            let m = rest.isEmpty ? 0 : Int(rest)
            if let h, let m, m < 60 { minutes = h * 60 + m }
        }
        guard let minutes, (1...600).contains(minutes) else { return nil }
        return minutes
    }

    private(set) var endDate: Date?
    private(set) var pausedRemaining: TimeInterval?
    private(set) var total: TimeInterval = 0
    /// Set for a few seconds after the timer ends, so the panel can say so.
    private(set) var justFinished = false

    private var finishTask: Task<Void, Never>?
    private let notificationID = "sweep.timer"

    var isActive: Bool { endDate != nil || pausedRemaining != nil }
    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date = .now) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        guard let endDate else { return 0 }
        return max(0, endDate.timeIntervalSince(now))
    }

    func progress(at now: Date = .now) -> Double {
        total > 0 ? 1 - remaining(at: now) / total : 0
    }

    func start(minutes: Int) {
        total = TimeInterval(minutes * 60)
        pausedRemaining = nil
        justFinished = false
        run(for: total)
    }

    func pause() {
        guard let endDate else { return }
        pausedRemaining = max(0, endDate.timeIntervalSinceNow)
        self.endDate = nil
        cancelPending()
    }

    func resume() {
        guard let left = pausedRemaining else { return }
        pausedRemaining = nil
        run(for: left)
    }

    func addFiveMinutes() {
        total += 300
        if let left = pausedRemaining {
            pausedRemaining = left + 300
        } else if let endDate {
            run(for: endDate.timeIntervalSinceNow + 300)
        }
    }

    func stop() {
        endDate = nil
        pausedRemaining = nil
        total = 0
        cancelPending()
    }

    // MARK: Private

    private func run(for seconds: TimeInterval) {
        cancelPending()
        let end = Date.now.addingTimeInterval(seconds)
        endDate = end
        scheduleNotification(after: seconds)
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finish() {
        endDate = nil
        pausedRemaining = nil
        total = 0
        justFinished = true
        ring()
        let keep = keepRinging
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(keep ? 600 : 8)) // a ringing timer gives up after 10 minutes
            self?.silence()
        }
    }

    private var beepTask: Task<Void, Never>?

    /// Settings: keep the chime going until the timer is stopped or restarted.
    var keepRinging: Bool = UserDefaults.standard.bool(forKey: "timerKeepRinging") {
        didSet { UserDefaults.standard.set(keepRinging, forKey: "timerKeepRinging") }
    }

    var isRinging: Bool { beepTask != nil }

    /// Plays the soft chime once, or every few seconds when `keepRinging` is on.
    private func ring() {
        beepTask?.cancel()
        let repeatChime = keepRinging
        beepTask = Task { [weak self] in
            repeat {
                guard !Task.isCancelled else { return }
                Chime.play()
                try? await Task.sleep(for: .seconds(3))
            } while repeatChime && !Task.isCancelled
            if !Task.isCancelled { self?.beepTask = nil }
        }
    }

    /// Plays the chime now, for the setting's preview.
    static func previewChime() { Chime.play() }

    /// Stops the end-of-timer beeps early.
    func silence() {
        beepTask?.cancel()
        beepTask = nil
        justFinished = false
    }

    private func cancelPending() {
        beepTask?.cancel()
        beepTask = nil
        finishTask?.cancel()
        finishTask = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID])
    }

    /// Delivered by macOS at the right time, even if the Mac's screen is locked.
    private func scheduleNotification(after seconds: TimeInterval) {
        guard seconds >= 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Time's up"
        content.body = "Your Sweep timer has finished."
        content.sound = nil  // the app plays its own beeps
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger))
    }
}

extension TimeInterval {
    /// "24:05", or "1:02:10" past an hour.
    var clockText: String {
        let s = Int(self.rounded(.up))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// A soft three-note chime (E5, G5, C6) made of sine tones with a bell-like fade. Quiet, never harsh.
enum Chime {
    private static let sound: NSSound? = {
        let rate = 44_100.0
        // A short lead-in of silence: Bluetooth headphones that were idle cut the start of a sound.
        let lead = 0.4
        let notes: [(freq: Double, start: Double)] = [(659.25, lead), (783.99, lead + 0.18), (1046.5, lead + 0.36)]
        let length = lead + 2.0
        var samples = [Float](repeating: 0, count: Int(rate * length))
        for note in notes {
            let begin = Int(note.start * rate)
            for i in begin..<samples.count {
                let t = Double(i - begin) / rate
                let attack = min(1, t / 0.012)                  // no click at the start
                let decay = exp(-t * 2.4)                       // bell-like fade
                let tone = sin(2 * .pi * note.freq * t) + 0.25 * sin(2 * .pi * note.freq * 2 * t)
                samples[i] += Float(tone * attack * decay * 0.3)
            }
        }
        // 16-bit mono WAV in memory.
        var data = Data()
        func append<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; data.append(Data(bytes: &x, count: MemoryLayout<T>.size)) }
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
        data.append("RIFF".data(using: .ascii)!); append(UInt32(36 + pcm.count * 2))
        data.append("WAVEfmt ".data(using: .ascii)!); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append("data".data(using: .ascii)!); append(UInt32(pcm.count * 2))
        pcm.forEach { append($0) }
        return NSSound(data: data)
    }()

    static func play() {
        guard let sound else { return }
        sound.stop()
        sound.play()
    }
}
