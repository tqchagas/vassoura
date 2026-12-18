// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Vassoura",
    defaultLocalization: "pt-BR",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "VassouraCore", targets: ["VassouraCore"]),
        .executable(name: "VassouraApp", targets: ["VassouraApp"])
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
            name: "VassouraCore",
            dependencies: ["CSystemScanner"]
        ),
        .executableTarget(
            name: "VassouraApp",
            dependencies: ["VassouraCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "VassouraCoreTests",
            dependencies: ["VassouraCore"]
        )
    ]
)
