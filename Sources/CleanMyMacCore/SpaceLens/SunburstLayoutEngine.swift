import CoreGraphics
import Foundation

public struct SunburstArc: Sendable, Hashable, Identifiable {
    public let id: String
    public let nodeIndex: Int32
    public let name: String
    public let depth: Int
    public let startAngle: Double
    public let endAngle: Double
    public let innerRadiusFraction: Double
    public let outerRadiusFraction: Double
    public let sizeBytes: UInt64
    public let itemCount: UInt32
    public let colorIndex: Int
    public let isDirectory: Bool
    public let isProtected: Bool
    public let isAggregatedOther: Bool
    public let aggregatedItemCount: Int

    public init(
        id: String,
        nodeIndex: Int32,
        name: String,
        depth: Int,
        startAngle: Double,
        endAngle: Double,
        innerRadiusFraction: Double,
        outerRadiusFraction: Double,
        sizeBytes: UInt64,
        itemCount: UInt32,
        colorIndex: Int,
        isDirectory: Bool,
        isProtected: Bool,
        isAggregatedOther: Bool = false,
        aggregatedItemCount: Int = 0
    ) {
        self.id = id
        self.nodeIndex = nodeIndex
        self.name = name
        self.depth = depth
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.innerRadiusFraction = innerRadiusFraction
        self.outerRadiusFraction = outerRadiusFraction
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.colorIndex = colorIndex
        self.isDirectory = isDirectory
        self.isProtected = isProtected
        self.isAggregatedOther = isAggregatedOther
        self.aggregatedItemCount = aggregatedItemCount
    }

    public var sweepAngle: Double {
        endAngle - startAngle
    }
}

public struct SunburstLayout: Sendable, Hashable {
    public let focusedNodeIndex: Int32
    public let focusedName: String
    public let focusedSizeBytes: UInt64
    public let focusedItemCount: UInt32
    public let innerHoleRatio: Double
    public let arcs: [SunburstArc]

    public init(
        focusedNodeIndex: Int32,
        focusedName: String,
        focusedSizeBytes: UInt64,
        focusedItemCount: UInt32,
        innerHoleRatio: Double,
        arcs: [SunburstArc]
    ) {
        self.focusedNodeIndex = focusedNodeIndex
        self.focusedName = focusedName
        self.focusedSizeBytes = focusedSizeBytes
        self.focusedItemCount = focusedItemCount
        self.innerHoleRatio = innerHoleRatio
        self.arcs = arcs
    }
}

public enum SunburstHitResult: Sendable, Hashable {
    case none
    case center
    case arc(SunburstArc)
}

/// Pure Swift layout & polar hit-testing engine for Space Lens concentric rings.
public struct SunburstLayoutEngine: Sendable {
    public let maxDepth: Int
    public let minSweepRadians: Double
    public let innerHoleRatio: Double
    public let paletteCount: Int

    private static let startOrigin: Double = -.pi / 2.0

    public init(
        maxDepth: Int = 4,
        minSweepRadians: Double = 0.018,
        innerHoleRatio: Double = 0.25,
        paletteCount: Int = 10
    ) {
        self.maxDepth = max(1, maxDepth)
        self.minSweepRadians = max(0.002, minSweepRadians)
        self.innerHoleRatio = min(max(innerHoleRatio, 0.12), 0.5)
        self.paletteCount = max(1, paletteCount)
    }

    public func buildLayout(arena: DiskTreeArena, focusedNodeIndex: Int32) -> SunburstLayout {
        let idx = Int(focusedNodeIndex)
        guard idx >= 0 && idx < arena.nodes.count else {
            return SunburstLayout(
                focusedNodeIndex: 0,
                focusedName: "",
                focusedSizeBytes: 0,
                focusedItemCount: 0,
                innerHoleRatio: innerHoleRatio,
                arcs: []
            )
        }

        let focusedNode = arena.nodes[idx]
        let focusedName = arena.name(for: focusedNodeIndex)
        var arcs: [SunburstArc] = []
        arcs.reserveCapacity(160)

        let ringWidth = (1.0 - innerHoleRatio) / Double(maxDepth)

        func layoutChildren(
            of parentIndex: Int32,
            depth: Int,
            startAngle: Double,
            endAngle: Double,
            inheritedColor: Int?
        ) {
            guard depth <= maxDepth else { return }
            let span = endAngle - startAngle
            guard span >= minSweepRadians else { return }

            let childIndices = arena.children(of: parentIndex)
            let nonEmptyChildren = childIndices
                .filter { arena.nodes[Int($0)].allocatedSize > 0 }
                .sorted { arena.nodes[Int($0)].allocatedSize > arena.nodes[Int($1)].allocatedSize }

            guard !nonEmptyChildren.isEmpty else { return }

            let totalBytes = nonEmptyChildren.reduce(UInt64(0)) { $0 &+ arena.nodes[Int($1)].allocatedSize }
            guard totalBytes > 0 else { return }

            let innerR = innerHoleRatio + Double(depth - 1) * ringWidth
            let outerR = innerHoleRatio + Double(depth) * ringWidth

            var cursorAngle = startAngle
            var otherBytes: UInt64 = 0
            var otherCount = 0
            var visibleOrdinal = 0

            for childIdx in nonEmptyChildren {
                let node = arena.nodes[Int(childIdx)]
                let proportion = Double(node.allocatedSize) / Double(totalBytes)
                let sweep = proportion * span

                if sweep < minSweepRadians {
                    otherBytes &+= node.allocatedSize
                    otherCount += 1
                    continue
                }

                let arcStart = cursorAngle
                let arcEnd = min(endAngle, cursorAngle + sweep)
                cursorAngle = arcEnd

                let colorIdx = inheritedColor ?? (visibleOrdinal % paletteCount)
                visibleOrdinal += 1

                let arc = SunburstArc(
                    id: "n-\(childIdx)",
                    nodeIndex: childIdx,
                    name: arena.name(for: childIdx),
                    depth: depth,
                    startAngle: arcStart,
                    endAngle: arcEnd,
                    innerRadiusFraction: innerR,
                    outerRadiusFraction: outerR,
                    sizeBytes: node.allocatedSize,
                    itemCount: node.isDirectory ? node.itemCount : 1,
                    colorIndex: colorIdx,
                    isDirectory: node.isDirectory,
                    isProtected: node.isProtected
                )
                arcs.append(arc)

                if node.isDirectory && !node.isPackageBundle && depth < maxDepth {
                    layoutChildren(
                        of: childIdx,
                        depth: depth + 1,
                        startAngle: arcStart,
                        endAngle: arcEnd,
                        inheritedColor: colorIdx
                    )
                }
            }

            if otherCount > 0 && otherBytes > 0 {
                let remainingSweep = endAngle - cursorAngle
                if remainingSweep > 0.002 {
                    let otherArc = SunburstArc(
                        id: "other-\(parentIndex)-\(depth)",
                        nodeIndex: -1,
                        name: "Outros (\(otherCount) itens)",
                        depth: depth,
                        startAngle: cursorAngle,
                        endAngle: endAngle,
                        innerRadiusFraction: innerR,
                        outerRadiusFraction: outerR,
                        sizeBytes: otherBytes,
                        itemCount: UInt32(otherCount),
                        colorIndex: inheritedColor ?? (visibleOrdinal % paletteCount),
                        isDirectory: false,
                        isProtected: false,
                        isAggregatedOther: true,
                        aggregatedItemCount: otherCount
                    )
                    arcs.append(otherArc)
                }
            }
        }

        layoutChildren(
            of: focusedNodeIndex,
            depth: 1,
            startAngle: Self.startOrigin,
            endAngle: Self.startOrigin + 2.0 * .pi,
            inheritedColor: nil
        )

        return SunburstLayout(
            focusedNodeIndex: focusedNodeIndex,
            focusedName: focusedName,
            focusedSizeBytes: focusedNode.allocatedSize,
            focusedItemCount: focusedNode.itemCount,
            innerHoleRatio: innerHoleRatio,
            arcs: arcs
        )
    }

    public func hitTest(
        point: CGPoint,
        center: CGPoint,
        maxRadius: Double,
        layout: SunburstLayout
    ) -> SunburstHitResult {
        guard maxRadius > 0 else { return .none }
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = hypot(dx, dy)
        let normalizedRadius = distance / maxRadius

        if normalizedRadius < layout.innerHoleRatio {
            return .center
        }
        if normalizedRadius > 1.0 {
            return .none
        }

        var angle = atan2(dy, dx)
        while angle < Self.startOrigin {
            angle += 2.0 * .pi
        }
        while angle >= Self.startOrigin + 2.0 * .pi {
            angle -= 2.0 * .pi
        }

        for arc in layout.arcs {
            if normalizedRadius >= arc.innerRadiusFraction
                && normalizedRadius <= arc.outerRadiusFraction
                && angle >= arc.startAngle
                && angle <= arc.endAngle {
                return .arc(arc)
            }
        }

        return .none
    }

    public func breadcrumbs(for nodeIndex: Int32, in arena: DiskTreeArena) -> [Int32] {
        guard !arena.nodes.isEmpty else { return [] }
        var trail: [Int32] = []
        var cursor = nodeIndex
        var guardCounter = 0
        while cursor >= 0 && Int(cursor) < arena.nodes.count && guardCounter < 256 {
            trail.append(cursor)
            if cursor == 0 { break }
            cursor = arena.nodes[Int(cursor)].parentIndex
            guardCounter += 1
        }
        return trail.reversed()
    }
}
