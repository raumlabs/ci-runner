import Darwin
import Foundation
import IOKit.ps
import RunnerCore

/// Reads this Mac's CPU, memory, disk, network and power. CPU and network are rates, so each reading
/// is measured against the one before it.
final class UsageSampler {
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastBytes: (down: UInt64, up: UInt64, at: Date)?

    func sample() -> Usage {
        let (down, up) = network()
        let (used, total) = memory()
        let (free, capacity) = disk()
        let (battery, charging) = power()
        return Usage(cpu: cpu(), memoryUsed: used, memoryTotal: total, diskFree: free, diskTotal: capacity,
                     down: down, up: up, battery: battery, charging: charging)
    }

    private func cpu() -> Double {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let user = UInt64(load.cpu_ticks.0), system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2), nice = UInt64(load.cpu_ticks.3)
        let busy = user + system + nice, total = busy + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return 0 }
        return Double(busy - last.busy) / Double(total - last.total)
    }

    /// Memory used as Activity Monitor counts it: app memory, wired and compressed.
    private func memory() -> (UInt64, UInt64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard r == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(stats.internal_page_count) - UInt64(min(stats.purgeable_count, stats.internal_page_count))
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    private func disk() -> (UInt64, UInt64) {
        let values = try? Paths.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (UInt64(values?.volumeAvailableCapacityForImportantUsage ?? 0), UInt64(values?.volumeTotalCapacity ?? 0))
    }

    var freeDisk: UInt64 { disk().0 }

    /// Bytes through the Mac's own interfaces (en*), so a VM's traffic counts once.
    private func network() -> (Double, Double) {
        var down: UInt64 = 0, up: UInt64 = 0
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let head = first else { return (0, 0) }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: ifa.pointee.ifa_name).hasPrefix("en"),
                  let raw = ifa.pointee.ifa_data else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            down += UInt64(data.ifi_ibytes)
            up += UInt64(data.ifi_obytes)
        }
        let now = Date()
        defer { lastBytes = (down, up, now) }
        guard let last = lastBytes else { return (0, 0) }
        let seconds = now.timeIntervalSince(last.at)
        guard seconds > 0 else { return (0, 0) }
        // The counters are 32-bit and wrap at 4 GB.
        func delta(_ a: UInt64, _ b: UInt64) -> UInt64 { b >= a ? b - a : b + (1 << 32) - a }
        return (Double(delta(last.down, down)) / seconds, Double(delta(last.up, up)) / seconds)
    }

    private func power() -> (Int?, Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let level = d[kIOPSCurrentCapacityKey] as? Int
            let charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
            return (level, charging)
        }
        return (nil, false)
    }
}
