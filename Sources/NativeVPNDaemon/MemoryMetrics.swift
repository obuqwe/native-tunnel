import Darwin
import Foundation

/// Measures macOS physical memory footprint (the value Activity Monitor reports),
/// rather than resident set size.
enum MemoryMetrics {
    /// Physical footprint of the current process (`nativevpnd`).
    static func currentProcessPhysFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )

        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(
                to: integer_t.self,
                capacity: Int(count)
            ) { integerPointer in
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    integerPointer,
                    &count
                )
            }
        }

        guard result == KERN_SUCCESS else {
            return 0
        }
        return UInt64(info.phys_footprint)
    }

    /// Physical footprint of another process, such as the `sing-box` child.
    /// Returns `0` when the kernel refuses the query or the process is gone.
    static func processPhysFootprintBytes(pid: Int32) -> UInt64 {
        guard pid > 0 else {
            return 0
        }

        var info = rusage_info_v4()
        let result: Int32 = withUnsafeMutablePointer(to: &info) { pointer in
            let rawPointer = UnsafeMutableRawPointer(pointer)
                .assumingMemoryBound(to: rusage_info_t?.self)
            return proc_pid_rusage(pid, RUSAGE_INFO_V4, rawPointer)
        }

        guard result == 0 else {
            return 0
        }
        return info.ri_phys_footprint
    }
}
