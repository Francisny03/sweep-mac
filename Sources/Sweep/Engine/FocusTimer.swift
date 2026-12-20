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
        CrashContext.doing("Timer", "ringing at the end of the timer")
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

    /// Plays the end sound (Bubble five times, 1.5 s apart), once or, with `keepRinging`, again and again.
    private func ring() {
        beepTask?.cancel()
        let again = keepRinging
        beepTask = Task { [weak self] in
            repeat {
                guard !Task.isCancelled else { return }
                Chime.play()
                try? await Task.sleep(for: .seconds(Chime.duration + Chime.pause))
            } while again && !Task.isCancelled
            if !Task.isCancelled { self?.beepTask = nil }
        }
    }

    /// Plays the end sound now, for the setting's preview.
    static func previewChime() { Chime.play() }

    /// Stops the end-of-timer beeps early.
    func silence() {
        CrashContext.done()
        Chime.stop()
        beepTask?.cancel()
        beepTask = nil
        justFinished = false
    }

    private func cancelPending() {
        if beepTask != nil { Chime.stop() }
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
        content.title = L("Time's up")
        content.body = L("Your Sweep timer has finished.")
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

/// The timer's end sound, "Bubble": two soft rising blips, played five times with 1.5 s between them.
/// Built as one sound so the timing is exact.
enum Chime {
    static let repeats = 5
    static let pause = 1.5
    private static let rate = 44_100.0
    /// Silence first: Bluetooth headphones that were idle cut the start of a sound.
    private static let lead = 0.4
    /// One bubble: (start frequency, start time, length).
    private static let blips: [(freq: Double, start: Double, length: Double)] = [(440, 0, 0.22), (587.33, 0.24, 0.26)]
    private static let bubbleLength = 0.55

    static var duration: Double { sound?.duration ?? 0 }

    private static let sound: NSSound? = {
        let total = lead + Double(repeats) * bubbleLength + Double(repeats - 1) * pause
        var samples = [Float](repeating: 0, count: Int(rate * total))
        for n in 0..<repeats {
            let offset = lead + Double(n) * (bubbleLength + pause)
            for blip in blips { add(blip, at: offset + blip.start, into: &samples) }
        }
        return NSSound(data: wav(samples))
    }()

    /// A sine that glides up by half an octave, with a quick attack and a soft fade.
    private static func add(_ blip: (freq: Double, start: Double, length: Double), at time: Double, into samples: inout [Float]) {
        let decay = blip.length / 2.5
        let glide = blip.length * 0.8
        let end = blip.length + decay * 3
        let first = Int(time * rate)
        var phase = 0.0
        for i in 0..<Int(end * rate) where first + i < samples.count {
            let t = Double(i) / rate
            let freq = blip.freq * pow(1.5, min(t, glide) / glide)
            phase += 2 * .pi * freq / rate
            let env = t < 0.01 ? t / 0.01 : exp(-(t - 0.01) / decay)
            samples[first + i] += Float(sin(phase) * env * 0.45)
        }
    }

    /// 16-bit mono WAV in memory.
    private static func wav(_ samples: [Float]) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; data.append(Data(bytes: &x, count: MemoryLayout<T>.size)) }
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
        data.append("RIFF".data(using: .ascii)!); append(UInt32(36 + pcm.count * 2))
        data.append("WAVEfmt ".data(using: .ascii)!); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append("data".data(using: .ascii)!); append(UInt32(pcm.count * 2))
        pcm.forEach { append($0) }
        return data
    }

    static func play() {
        guard let sound else { return }
        sound.stop()
        sound.play()
    }

    static func stop() { sound?.stop() }
}
