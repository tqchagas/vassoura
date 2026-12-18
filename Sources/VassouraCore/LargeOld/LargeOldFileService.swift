import Foundation

public struct LargeOldFileService: Sendable {
    private let safetyGuard: SafetyGuard

    public init(safetyGuard: SafetyGuard = SafetyGuard()) {
        self.safetyGuard = safetyGuard
    }

    /// Extracts and filters large/old cleanable items directly from a scanned `DiskTreeArena` in memory.
    /// Protected subtrees and package interiors are never exposed.
    public func extractItems(
        from arena: DiskTreeArena,
        filter: LargeOldFilter = LargeOldFilter(),
        referenceDate: Date = Date(),
        useModificationDateOnly: Bool = false,
        maxResults: Int = 2000
    ) -> [LargeOldFileItem] {
        guard !arena.nodes.isEmpty else { return [] }

        let nowEpoch = referenceDate.timeIntervalSince1970
        let ageCutoffEpoch: Double? = filter.age.minimumAgeSeconds.map { nowEpoch - $0 }
        let query = filter.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var items: [LargeOldFileItem] = []
        items.reserveCapacity(256)

        var stack: [Int32] = [0]
        while let currentIdx = stack.popLast() {
            let children = arena.children(of: currentIdx)
            for childIdx in children {
                let node = arena.nodes[Int(childIdx)]
                if node.isRemoved || node.isSymlink || node.isProtected {
                    continue
                }

                // Fast size prune: directories hold sum of all descendants, so any subtree
                // smaller than minSizeBytes cannot contain a qualifying file.
                if node.allocatedSize < filter.minSizeBytes {
                    continue
                }

                if node.isDirectory && !node.isPackageBundle {
                    stack.append(childIdx)
                    continue
                }

                // Candidate: regular file OR atomic package bundle (.xcarchive, .app, .pkg, etc.)
                let name = arena.name(for: childIdx)
                if !query.isEmpty && !name.lowercased().contains(query) {
                    continue
                }

                let category = LargeOldCategory.classify(
                    fileName: name,
                    isPackageBundle: node.isPackageBundle
                )
                if filter.category != .all && category != filter.category {
                    continue
                }

                let relevantTimestamp: Int64
                if useModificationDateOnly {
                    relevantTimestamp = node.modifiedTimestamp
                } else {
                    relevantTimestamp = max(node.accessedTimestamp, node.modifiedTimestamp)
                }

                if let cutoff = ageCutoffEpoch, relevantTimestamp > 0 {
                    if Double(relevantTimestamp) > cutoff {
                        continue
                    }
                }

                let url = arena.url(for: childIdx)
                guard safetyGuard.validate(url, intent: .largeOrOldFile).isAllowed else {
                    continue
                }

                items.append(
                    LargeOldFileItem(
                        nodeIndex: childIdx,
                        name: name,
                        url: url,
                        sizeBytes: node.allocatedSize,
                        lastRelevantDate: Date(timeIntervalSince1970: TimeInterval(max(0, relevantTimestamp))),
                        category: category,
                        isPackageBundle: node.isPackageBundle
                    )
                )
            }
        }

        switch filter.sortOrder {
        case .largestFirst:
            items.sort { $0.sizeBytes > $1.sizeBytes }
        case .oldestFirst:
            items.sort { $0.lastRelevantDate < $1.lastRelevantDate }
        case .nameAscending:
            items.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        if items.count > maxResults {
            return Array(items.prefix(maxResults))
        }
        return items
    }
}
