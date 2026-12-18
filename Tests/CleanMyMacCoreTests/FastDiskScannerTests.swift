import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("FastDiskScanner APFS getattrlistbulk tests")
struct FastDiskScannerTests {

    private func makeTempTree() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func scansNestedTreeAndReconstructsPathsAndSizes() async throws {
        let root = try makeTempTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let subA = root.appendingPathComponent("SubA", isDirectory: true)
        let subB = root.appendingPathComponent("SubB/Deep", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subB, withIntermediateDirectories: true)

        let data1 = Data(repeating: 0x11, count: 16_384)
        let data2 = Data(repeating: 0x22, count: 32_768)
        let file1 = subA.appendingPathComponent("one.bin")
        let file2 = subB.appendingPathComponent("two.bin")
        try data1.write(to: file1)
        try data2.write(to: file2)

        let scanner = FastDiskScanner()
        let result = try await scanner.scanTree(rootURL: root)

        let rootNode = result.arena.nodes[0]
        #expect(rootNode.isDirectory)
        #expect(rootNode.allocatedSize >= UInt64(16_384 + 32_768))
        #expect(result.totalItems >= 5) // SubA, one.bin, SubB, Deep, two.bin

        let topChildren = result.arena.children(of: 0)
        let childNames = Set(topChildren.map { result.arena.name(for: $0) })
        #expect(childNames == ["SubA", "SubB"])

        // Verify URL reconstruction for nested file
        let subBIdx = try #require(topChildren.first { result.arena.name(for: $0) == "SubB" })
        let deepIdx = try #require(result.arena.children(of: subBIdx).first { result.arena.name(for: $0) == "Deep" })
        let twoIdx = try #require(result.arena.children(of: deepIdx).first { result.arena.name(for: $0) == "two.bin" })
        #expect(result.arena.url(for: twoIdx).standardizedFileURL.resolvingSymlinksInPath() == file2.standardizedFileURL.resolvingSymlinksInPath())
    }

    @Test func deduplicatesHardlinksSoSizeIsNotDoubleCounted() async throws {
        let root = try makeTempTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let original = root.appendingPathComponent("original.bin")
        let link1 = root.appendingPathComponent("hardlink1.bin")
        let link2 = root.appendingPathComponent("hardlink2.bin")

        let payload = Data(repeating: 0x42, count: 65_536)
        try payload.write(to: original)
        try FileManager.default.linkItem(at: original, to: link1)
        try FileManager.default.linkItem(at: original, to: link2)

        let scanner = FastDiskScanner()
        let measurement = await scanner.measureDirectory(url: root)

        // Allocated size should count the single 64 KB inode once (not ~192 KB)
        #expect(measurement.allocatedSize >= 65_536)
        #expect(measurement.allocatedSize < 120_000)
        #expect(measurement.itemCount == 3)
    }

    @Test func doesNotFollowCyclicSymlinks() async throws {
        let root = try makeTempTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let loopLink = folder.appendingPathComponent("loop")
        try FileManager.default.createSymbolicLink(at: loopLink, withDestinationURL: root)

        let scanner = FastDiskScanner()
        let result = try await scanner.scanTree(rootURL: root)
        #expect(result.totalItems >= 2)
        #expect(result.totalItems < 10)
    }

    @Test func subtractTrashedNodeUpdatesAncestorSizesInPlace() async throws {
        let root = try makeTempTree()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("big.bin")
        try Data(repeating: 0x7F, count: 65_536).write(to: file)

        let scanner = FastDiskScanner()
        var result = try await scanner.scanTree(rootURL: root)
        let beforeRootSize = result.arena.nodes[0].allocatedSize
        let subIdx = try #require(result.arena.children(of: 0).first)
        let fileIdx = try #require(result.arena.children(of: subIdx).first)
        let fileSize = result.arena.nodes[Int(fileIdx)].allocatedSize

        result.arena.markRemoved(nodeIndex: fileIdx)
        #expect(result.arena.nodes[Int(fileIdx)].allocatedSize == 0)
        #expect(result.arena.nodes[Int(subIdx)].allocatedSize == beforeRootSize - fileSize)
        #expect(result.arena.nodes[0].allocatedSize == beforeRootSize - fileSize)
    }
}
