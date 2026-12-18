import SwiftUI
import CleanMyMacCore

@main
struct CleanMyMacApp: App {
    var body: some Scene {
        WindowGroup("CleanMyMac") {
            Text("CleanMyMac \(CleanMyMacCoreVersion.current)")
                .padding()
        }
    }
}
