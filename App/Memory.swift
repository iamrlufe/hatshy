import Foundation
import os

nonisolated enum Memory {
    private static var info: task_vm_info_data_t {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return info
    }
    /// То самое число, по которому iOS решает, закрывать ли приложение.
    static var footprintMB: Int { Int(info.phys_footprint >> 20) }
    static var peakMB: Int { Int(info.ledger_phys_footprint_peak >> 20) }
    static var cpuTime: Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }
    static var availableMB: Int { os_proc_available_memory() >> 20 }
}
