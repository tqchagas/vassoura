// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanMyMac",
    defaultLocalization: "pt-BR",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "CleanMyMacCore", targets: ["CleanMyMacCore"]),
        .executable(name: "CleanMyMacApp", targets: ["CleanMyMacApp"])
    ],
    targets: [
        .target(
            name: "CSystemScanner",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-O3"], .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .target(
            name: "CleanMyMacCore",
            dependencies: ["CSystemScanner"]
        ),
        .executableTarget(
            name: "CleanMyMacApp",
            dependencies: ["CleanMyMacCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "CleanMyMacCoreTests",
            dependencies: ["CleanMyMacCore"]
        )
    ]
)
