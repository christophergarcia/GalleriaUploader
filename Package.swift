// swift-tools-version: 5.9
import Foundation
import PackageDescription

// Omit the generator and its test from incremental app builds.
let runFuzz = !(ProcessInfo.processInfo.environment["GALLERIA_FUZZ_SEED"] ?? "").isEmpty

// Exercise the same shared implementation and XCTest cases without building either app.
let package = Package(
    name: "GalleriaChecks",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GalleriaUploader", path: "Shared", exclude: ["Views"]),
        .testTarget(
            name: "GalleriaUploaderTests", dependencies: ["GalleriaUploader"],
            path: "Tests", exclude: runFuzz ? ["UI"] : ["UI", "UploaderFuzzTests.swift"]
        )
    ]
)
