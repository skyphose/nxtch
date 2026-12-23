import AppKit
import os

// MARK: Memory watchdog

/// nxtch's own memory, the "footprint" Activity Monitor shows, from one kernel call.
func memoryFootprint() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : nil
}

/// Processor time nxtch has used since launch, in seconds, all threads together.
func cpuSeconds() -> Double? {
    var u = rusage()
    guard getrusage(RUSAGE_SELF, &u) == 0 else { return nil }
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(u.ru_utime) + s(u.ru_stime)
}

/// Checks nxtch's memory and processor use once a minute. Past the memory budget it logs a warning, once. Far past it
/// (something is leaking) it logs a fault and restarts nxtch, which frees everything.
@MainActor
final class MemoryWatchdog {
    enum Verdict: Equatable { case fine, warn, restart }

    /// nxtch starts around 16 MB and sits between 20 and 30 MB after days of use (measured on
    /// 0.6.8 and 0.6.9: 29.7 MB after a week, peaks of 32 to 44).
    /// The warning was at 150 MB until a photo held in memory took nxtch to 90 without a word.
    nonisolated static let warnBytes: UInt64 = 80 << 20
    nonisolated static let restartBytes: UInt64 = 400 << 20
    /// No restart this soon after launch, so a leak that fills up in seconds can't loop.
    nonisolated static let minUptime: TimeInterval = 10 * 60

    nonisolated static func verdict(_ bytes: UInt64, uptime: TimeInterval) -> Verdict {
        if bytes >= restartBytes, uptime >= minUptime { return .restart }
        return bytes >= warnBytes ? .warn : .fine
    }

    /// The same idea for the processor. nxtch uses about 1% of a core with audio playing, so
    /// half a core for a whole minute is something stuck in a loop. In 0.6.10 a crashed helper
    /// left one core spinning per crash until nxtch was quit, and nothing noticed. Five such
    /// minutes in a row is logged, ten restarts nxtch.
    nonisolated static let busyShare = 0.5
    nonisolated static let busyWarnMinutes = 5
    nonisolated static let busyRestartMinutes = 10

    nonisolated static func cpuVerdict(busyMinutes: Int) -> Verdict {
        busyMinutes >= busyRestartMinutes ? .restart : busyMinutes >= busyWarnMinutes ? .warn : .fine
    }

    private let launched = Date()
    private var warned = false
    private var cpuWarned = false
    private var busyMinutes = 0
    private var lastCPU: (used: Double, at: Date)?
    private var timer: Timer?

    init() { timer = .repeating(60, tolerance: 15) { [weak self] in self?.check() } }

    private func check() {
        checkCPU()
        guard let used = memoryFootprint() else { return }
        let mb = used >> 20
        switch Self.verdict(used, uptime: Date().timeIntervalSince(launched)) {
        case .fine: warned = false   // back to normal: the next time it grows is logged too
        case .warn:
            if !warned { warned = true; Log.memory.error("using \(mb, privacy: .public) MB, past the \(Self.warnBytes >> 20, privacy: .public) MB warning line") }
        case .restart:
            Log.memory.fault("using \(mb, privacy: .public) MB, past \(Self.restartBytes >> 20, privacy: .public) MB: restarting")
            restart()
        }
    }

    private func checkCPU() {
        guard let used = cpuSeconds() else { return }
        let now = Date()
        defer { lastCPU = (used, now) }
        // A gap far longer than the timer's minute means the Mac slept: not a full minute's reading.
        guard let last = lastCPU, case let wall = now.timeIntervalSince(last.at), wall > 30, wall < 120 else { return }
        let share = (used - last.used) / wall
        busyMinutes = share >= Self.busyShare ? busyMinutes + 1 : 0
        switch Self.cpuVerdict(busyMinutes: busyMinutes) {
        case .fine: return
        case .warn:
            if !cpuWarned { cpuWarned = true; Log.memory.error("using \(Int(share * 100), privacy: .public)% of a core for \(self.busyMinutes, privacy: .public) minutes: something is stuck") }
        case .restart:
            Log.memory.fault("using \(Int(share * 100), privacy: .public)% of a core for \(self.busyMinutes, privacy: .public) minutes: restarting")
            restart()
        }
    }

    /// Opens a fresh copy a second after this one quits. The bundle path goes in as an argument,
    /// never into the command text.
    private func restart() {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        relaunch.environment = [:]   // nothing inherited, like the now-playing helper
        try? relaunch.run()
        NSApp.terminate(nil)
    }
}
