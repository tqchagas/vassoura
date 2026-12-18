import Testing
@testable import VassouraCore

@Test func coreVersionIsNotEmpty() {
    #expect(!VassouraCoreVersion.current.isEmpty)
}
