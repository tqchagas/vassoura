import Foundation

public enum VersionComparator {
    /// Returns true if `candidate` is strictly newer than `current`.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    /// Returns true if `osVersion` is >= `minimumVersion`.
    public static func meetsMinimum(_ osVersion: String, minimum minimumVersion: String) -> Bool {
        compare(osVersion, minimumVersion) != .orderedAscending
    }

    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = normalize(lhs)
        let b = normalize(rhs)
        if a == b { return .orderedSame }

        let (aCore, aPre) = splitPrerelease(a)
        let (bCore, bPre) = splitPrerelease(b)

        let aParts = numericComponents(aCore)
        let bParts = numericComponents(bCore)
        let maxCount = max(aParts.count, bParts.count)

        for i in 0..<maxCount {
            let av = i < aParts.count ? aParts[i] : 0
            let bv = i < bParts.count ? bParts[i] : 0
            if av != bv {
                return av > bv ? .orderedDescending : .orderedAscending
            }
        }

        // Core versions are equal: release > prerelease (e.g. 2.0.0 > 2.0.0-beta.3)
        switch (aPre, bPre) {
        case (nil, nil):
            return a.localizedStandardCompare(b)
        case (nil, .some):
            return .orderedDescending
        case (.some, nil):
            return .orderedAscending
        case (.some(let ap), .some(let bp)):
            return ap.localizedStandardCompare(bp)
        }
    }

    private static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            let next = s.dropFirst()
            if let first = next.first, first.isNumber {
                s = String(next)
            }
        }
        return s
    }

    private static func splitPrerelease(_ version: String) -> (String, String?) {
        if let dashIdx = version.firstIndex(of: "-") {
            let core = String(version[..<dashIdx])
            let pre = String(version[version.index(after: dashIdx)...])
            return (core, pre.isEmpty ? nil : pre)
        }
        return (version, nil)
    }

    private static func numericComponents(_ core: String) -> [Int] {
        core.split(separator: ".").map { segment in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }
}
