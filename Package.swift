// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Command Line Tools ships Swift Testing's macro plugin outside the plugin
// search path used by the Swift Build engine, which breaks incremental builds.
// Add it explicitly when the CLT-only plugin directory exists.
let commandLineTestingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: commandLineTestingPlugins)
    ? [.unsafeFlags(["-plugin-path", commandLineTestingPlugins])]
    : []

let package = Package(
    name: "PianoMan",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PianoManCore", targets: ["PianoManCore"]),
        .library(name: "PianoManMedia", targets: ["PianoManMedia"]),
        .executable(name: "PianoMan", targets: ["PianoMan"]),
    ],
    targets: [
        .target(name: "PianoManCore"),
        .target(name: "PianoManMedia", dependencies: ["PianoManCore"]),
        .executableTarget(name: "PianoMan", dependencies: ["PianoManCore", "PianoManMedia"]),
        .testTarget(
            name: "PianoManCoreTests",
            dependencies: ["PianoManCore"],
            swiftSettings: testSwiftSettings
        ),
    ]
)
