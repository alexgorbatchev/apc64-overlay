import Darwin
import Foundation

@MainActor
public final class AppResourceMonitor: ObservableObject {
    @Published public private(set) var cpuPercent: Double = 0.0
    @Published public private(set) var memoryMB: Double = 0.0

    private var timer: Timer?
    private var lastWallTime: CFAbsoluteTime?
    private var lastProcessCPUTime: Double?

    public init(autoStart: Bool = true) {
        sample()
        if autoStart {
            timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.sample()
                }
            }
        }
    }

    deinit {
        timer?.invalidate()
    }

    public func sample() {
        let now = CFAbsoluteTimeGetCurrent()
        let (cpuSeconds, residentBytes) = Self.readCurrentProcessStats()
        if let residentBytes {
            memoryMB = Double(residentBytes) / (1024.0 * 1024.0)
        }
        if let cpuSeconds {
            if let prevWall = lastWallTime, let prevCPU = lastProcessCPUTime, now > prevWall {
                let deltaCPU = max(0, cpuSeconds - prevCPU)
                let deltaWall = now - prevWall
                cpuPercent = min(999.9, (deltaCPU / deltaWall) * 100.0)
            }
            lastWallTime = now
            lastProcessCPUTime = cpuSeconds
        }
    }

    public var formattedReadout: String {
        String(format: "App CPU %.1f%% · RAM %.0f MB", cpuPercent, max(1.0, memoryMB))
    }

    public static func readCurrentProcessStats() -> (cpuSeconds: Double?, residentBytes: UInt64?) {
        var basicInfo = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let basicStatus = withUnsafeMutablePointer(to: &basicInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &basicCount)
            }
        }
        let residentBytes: UInt64? = basicStatus == KERN_SUCCESS ? basicInfo.resident_size : nil

        var threadInfo = task_thread_times_info()
        var threadCount = mach_msg_type_number_t(MemoryLayout<task_thread_times_info>.size / MemoryLayout<integer_t>.size)
        let threadStatus = withUnsafeMutablePointer(to: &threadInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(threadCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), $0, &threadCount)
            }
        }

        var cpuSeconds: Double?
        if basicStatus == KERN_SUCCESS && threadStatus == KERN_SUCCESS {
            let terminatedUser = Double(basicInfo.user_time.seconds) + Double(basicInfo.user_time.microseconds) / 1_000_000.0
            let terminatedSystem = Double(basicInfo.system_time.seconds) + Double(basicInfo.system_time.microseconds) / 1_000_000.0
            let liveUser = Double(threadInfo.user_time.seconds) + Double(threadInfo.user_time.microseconds) / 1_000_000.0
            let liveSystem = Double(threadInfo.system_time.seconds) + Double(threadInfo.system_time.microseconds) / 1_000_000.0
            cpuSeconds = terminatedUser + terminatedSystem + liveUser + liveSystem
        }

        return (cpuSeconds, residentBytes)
    }
}
