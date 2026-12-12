import Darwin

/// Thin, allocation-light wrappers over `sysctlbyname`.
///
/// Integer sysctls are not uniformly sized (some are 32-bit, some 64-bit), so
/// `int(_:)` asks the kernel for the size first and widens accordingly.
enum Sysctl {
    static func int(_ name: String) -> Int? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }
        switch size {
        case 4:
            var value: Int32 = 0
            guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
            return Int(value)
        case 8:
            var value: Int64 = 0
            guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
            return Int(value)
        default:
            return nil
        }
    }

    static func uint64(_ name: String) -> UInt64? {
        int(name).map { UInt64(truncatingIfNeeded: $0) }
    }

    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Reads a fixed-layout struct (e.g. `xsw_usage`, `loadavg`).
    static func value<T>(_ name: String, as _: T.Type) -> T? {
        var size = MemoryLayout<T>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard sysctlbyname(name, raw, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return raw.load(as: T.self)
    }
}
