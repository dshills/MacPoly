import Foundation

/// How long the system's USD tool may work. A busy Mac makes it wait without making its work larger, so the work is counted in
/// processor time. The clock only stops a tool that hangs.
struct ConverterLimit: Sendable {
    var processorSeconds = 20.0
    var clockSeconds = 300.0

    /// Why the tool has to stop, or nil while it may go on.
    func reached(by process: pid_t, since start: TimeInterval) -> String? {
        if let used = Self.processorSeconds(of: process), used > processorSeconds {
            return "Reading this USD file needs more than \(processorSeconds.formatted()) seconds of processor time. Save it with less detail or in smaller parts."
        }
        if ProcessInfo.processInfo.systemUptime - start > clockSeconds {
            return "The macOS tool that reads USD files did not finish within \(clockSeconds.formatted()) seconds. Try again when this Mac is less busy."
        }
        return nil
    }

    /// Time on all cores so far. Nil once the process has ended.
    static func processorSeconds(of process: pid_t) -> Double? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process, RUSAGE_INFO_V2, $0) }
        }
        var base = mach_timebase_info_data_t()
        guard result == 0, mach_timebase_info(&base) == KERN_SUCCESS, base.denom > 0 else { return nil }
        // The kernel counts in ticks of its own clock, which are not nanoseconds on Apple silicon.
        return Double(usage.ri_user_time + usage.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9
    }
}
