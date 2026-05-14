// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "InputSourceLock",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "InputSourceLock", targets: ["InputSourceLock"])
    ],
    targets: [
        .executableTarget(
            name: "InputSourceLock",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
