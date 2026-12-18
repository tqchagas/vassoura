import Foundation

enum DiskFormatting {
    static func bytes(_ value: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(min(value, UInt64(Int64.max))))
    }

    static func duration(_ seconds: Double) -> String {
        if seconds < 1.0 {
            return String(format: "%.0f ms", seconds * 1000)
        }
        return String(format: "%.1f s", seconds).replacingOccurrences(of: ".", with: ",")
    }

    static func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
