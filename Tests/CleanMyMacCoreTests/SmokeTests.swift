import Testing
@testable import CleanMyMacCore

@Test func coreVersionIsNotEmpty() {
    #expect(!CleanMyMacCoreVersion.current.isEmpty)
}
