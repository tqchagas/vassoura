import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("SunburstLayoutEngine tests")
struct SunburstLayoutEngineTests {

    private func makeSampleArena() -> DiskTreeArena {
        // Root (0) = 1000 bytes
        // ├── BigDir (1) = 700 bytes
        // │   ├── ChildA (4) = 500 bytes
        // │   └── ChildB (5) = 200 bytes
        // ├── MedFile (2) = 290 bytes
        // └── Tiny1..Tiny5 (3, 6, 7, 8, 9) = 2 bytes each (total 10 bytes = 1%, each 0.2%)
        var nameBuf = ContiguousArray<UInt8>()
        func addName(_ s: String) -> (UInt32, UInt16) {
            let offset = UInt32(nameBuf.count)
            let bytes = Array(s.utf8)
            nameBuf.append(contentsOf: bytes)
            return (offset, UInt16(bytes.count))
        }

        var nodes: [DiskNode] = [
            DiskNode(parentIndex: -1, firstChild: 1, nextSibling: -1, nameOffset: 0, nameLength: 0, flags: [.directory], allocatedSize: 1000, itemCount: 9, modifiedTimestamp: 0, accessedTimestamp: 0)
        ]

        let n1 = addName("BigDir")
        nodes.append(DiskNode(parentIndex: 0, firstChild: 4, nextSibling: 2, nameOffset: n1.0, nameLength: n1.1, flags: [.directory], allocatedSize: 700, itemCount: 2, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n2 = addName("MedFile.dmg")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: 3, nameOffset: n2.0, nameLength: n2.1, flags: [], allocatedSize: 290, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n3 = addName("Tiny1.txt")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: 6, nameOffset: n3.0, nameLength: n3.1, flags: [], allocatedSize: 2, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n4 = addName("ChildA.mov")
        nodes.append(DiskNode(parentIndex: 1, firstChild: -1, nextSibling: 5, nameOffset: n4.0, nameLength: n4.1, flags: [], allocatedSize: 500, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n5 = addName("ChildB.zip")
        nodes.append(DiskNode(parentIndex: 1, firstChild: -1, nextSibling: -1, nameOffset: n5.0, nameLength: n5.1, flags: [.protected], allocatedSize: 200, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n6 = addName("Tiny2.txt")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: 7, nameOffset: n6.0, nameLength: n6.1, flags: [], allocatedSize: 2, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n7 = addName("Tiny3.txt")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: 8, nameOffset: n7.0, nameLength: n7.1, flags: [], allocatedSize: 2, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n8 = addName("Tiny4.txt")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: 9, nameOffset: n8.0, nameLength: n8.1, flags: [], allocatedSize: 2, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        let n9 = addName("Tiny5.txt")
        nodes.append(DiskNode(parentIndex: 0, firstChild: -1, nextSibling: -1, nameOffset: n9.0, nameLength: n9.1, flags: [], allocatedSize: 2, itemCount: 1, modifiedTimestamp: 0, accessedTimestamp: 0))

        return DiskTreeArena(rootURL: URL(fileURLWithPath: "/Users/test"), nodes: nodes, nameBuffer: nameBuf)
    }

    @Test func computesConcentricRingsAndAggregatesTinySlicesIntoOther() throws {
        let arena = makeSampleArena()
        let engine = SunburstLayoutEngine(maxDepth: 4, minSweepRadians: 0.05)

        let layout = engine.buildLayout(arena: arena, focusedNodeIndex: 0)

        let ring1 = layout.arcs.filter { $0.depth == 1 }
        // Expect BigDir (70%), MedFile (29%), and 1 aggregated "Outros" arc for Tiny1..Tiny5 (1%)
        #expect(ring1.count == 3)
        let bigArc = try #require(ring1.first { $0.nodeIndex == 1 })
        let medArc = try #require(ring1.first { $0.nodeIndex == 2 })
        let otherArc = try #require(ring1.first { $0.isAggregatedOther })

        #expect(abs((bigArc.endAngle - bigArc.startAngle) - (2 * .pi * 0.7)) < 0.01)
        #expect(abs((medArc.endAngle - medArc.startAngle) - (2 * .pi * 0.29)) < 0.01)
        #expect(otherArc.aggregatedItemCount == 5)
        #expect(otherArc.sizeBytes == 10)

        // Ring 2 should have ChildA and ChildB nested strictly inside BigDir's angular span
        let ring2 = layout.arcs.filter { $0.depth == 2 }
        #expect(ring2.count == 2)
        for arc in ring2 {
            #expect(arc.startAngle >= bigArc.startAngle - 0.0001)
            #expect(arc.endAngle <= bigArc.endAngle + 0.0001)
        }

        // Protected flag propagated to ChildB
        let childBArc = try #require(ring2.first { $0.nodeIndex == 5 })
        #expect(childBArc.isProtected)
    }

    @Test func polarHitTestIdentifiesCenterRingAndExactArc() throws {
        let arena = makeSampleArena()
        let engine = SunburstLayoutEngine(maxDepth: 3, minSweepRadians: 0.05, innerHoleRatio: 0.26)
        let layout = engine.buildLayout(arena: arena, focusedNodeIndex: 0)

        let center = CGPoint(x: 200, y: 200)
        let maxRadius: Double = 180

        // Center hole hit
        let centerHit = engine.hitTest(
            point: CGPoint(x: 205, y: 205),
            center: center,
            maxRadius: maxRadius,
            layout: layout
        )
        #expect(centerHit == .center)

        // Outside disk hit
        let outsideHit = engine.hitTest(
            point: CGPoint(x: 395, y: 200),
            center: center,
            maxRadius: maxRadius,
            layout: layout
        )
        #expect(outsideHit == .none)

        // Midpoint of BigDir arc (depth 1)
        let bigArc = try #require(layout.arcs.first { $0.nodeIndex == 1 })
        let midAngle = (bigArc.startAngle + bigArc.endAngle) / 2.0
        let midRadius = ((bigArc.innerRadiusFraction + bigArc.outerRadiusFraction) / 2.0) * maxRadius
        let probe = CGPoint(
            x: center.x + cos(midAngle) * midRadius,
            y: center.y + sin(midAngle) * midRadius
        )
        let hit = engine.hitTest(point: probe, center: center, maxRadius: maxRadius, layout: layout)
        #expect(hit == .arc(bigArc))
    }

    @Test func breadcrumbsWalkFromRootToFocusedNode() {
        let arena = makeSampleArena()
        let engine = SunburstLayoutEngine()
        let trail = engine.breadcrumbs(for: 4, in: arena)
        #expect(trail == [0, 1, 4])
    }
}
