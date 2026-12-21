import Darwin
import Testing

/// The process's physical footprint (`TASK_VM_INFO`), the figure macOS enforces an extension's
/// memory limit on: now, and the highest it has been.
struct MemoryFootprint {
    let current: Int64
    let peak: Int64

    static func now() throws -> MemoryFootprint {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        try #require(result == KERN_SUCCESS)
        return MemoryFootprint(current: Int64(info.phys_footprint), peak: info.ledger_phys_footprint_peak)
    }
}
