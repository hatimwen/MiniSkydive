// swift-tools-version: 6.0
// MiniSkydive native macOS companion app (clean-room Swift Package).
import Foundation
import PackageDescription

let swift5Mode: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let cltFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let cltUsrLib = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
// Use the CLT Testing.framework only when the manifest is explicitly evaluated with CLT Swift.
// Xcode ships its matching Testing macros and must not be paired with the older CLT framework.
let usesCommandLineTools = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]?
    .contains("CommandLineTools") ?? false
let hasCLTTesting = usesCommandLineTools
    && FileManager.default.fileExists(atPath: cltFrameworks + "/Testing.framework")

let testSwiftSettings: [SwiftSetting] = swift5Mode + (
    hasCLTTesting
        ? [.unsafeFlags(["-F", cltFrameworks, "-Xfrontend", "-disable-cross-import-overlays"])]
        : []
)
let testLinkerSettings: [LinkerSetting] = hasCLTTesting
    ? [.unsafeFlags([
        "-F", cltFrameworks,
        "-Xlinker", "-rpath", "-Xlinker", cltFrameworks,
        "-Xlinker", "-rpath", "-Xlinker", cltUsrLib,
    ])]
    : []

let package = Package(
    name: "MiniSkydive",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MiniSkydiveKit", targets: ["MiniSkydiveKit"]),
        .executable(name: "MiniSkydiveApp", targets: ["MiniSkydiveApp"]),
    ],
    targets: [
        .target(
            name: "MiniSkydiveKit",
            swiftSettings: swift5Mode,
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        .executableTarget(
            name: "MiniSkydiveApp",
            dependencies: ["MiniSkydiveKit"],
            swiftSettings: swift5Mode,
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security"),
            ]
        ),
        .testTarget(
            name: "MiniSkydiveTests",
            dependencies: ["MiniSkydiveKit"],
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
    ]
)
