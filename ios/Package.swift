// swift-tools-version: 5.9
// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let vendorInc = "\(packageRoot)/Vendor/include"
let vendorLibIos = "\(packageRoot)/Vendor/lib/ios"
let vendorLibMac = "\(packageRoot)/Vendor/lib/mac"

let nativeLibs: [LinkerSetting] = [
    .linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("IOSurface"),
    .linkedFramework("CoreGraphics"), .linkedFramework("Foundation"),
    .linkedFramework("UIKit", .when(platforms: [.iOS])),
    .unsafeFlags(["-L\(vendorLibIos)", "-lncnn", "-lglslang", "-lopenmp", "-lMoltenVK"], .when(platforms: [.iOS])),
    .unsafeFlags(["-L\(vendorLibMac)", "-lncnn", "-lglslang", "-lopenmp", "-lMoltenVK"], .when(platforms: [.macOS])),
]

let package = Package(
    name: "QingTangALH",
    platforms: [.iOS("18.0"), .macOS(.v14)],
    products: [
        .library(name: "ALHCore", targets: ["ALHCore"]),
        .library(name: "ALHInference", targets: ["ALHInference"]),
        .library(name: "ALHImaging", targets: ["ALHImaging"]),
        .library(name: "ALHPipeline", targets: ["ALHPipeline"]),
        .library(name: "ALHMediaIO", targets: ["ALHMediaIO"]),
        .library(name: "ALHModelStore", targets: ["ALHModelStore"]),
        .library(name: "ALHPixel", targets: ["ALHPixel"]),
        .library(name: "ALHSuperRes", targets: ["ALHSuperRes"]),
        .library(name: "ALHVideoIO", targets: ["ALHVideoIO"]),
        .library(name: "ALHTimebase", targets: ["ALHTimebase"]),
        .library(name: "ALHDedup", targets: ["ALHDedup"]),
        .library(name: "ALHSystem", targets: ["ALHSystem"]),
        .library(name: "ALHVideoPipeline", targets: ["ALHVideoPipeline"]),
    ],
    targets: [
        .target(name: "ALHCore", path: "Packages/Core"),
        .target(name: "ALHModelStore", dependencies: ["ALHCore"], path: "Packages/ModelStore"),
        .target(name: "ALHInference", dependencies: ["ALHCore", "ALHModelStore"], path: "Packages/Inference"),
        .target(name: "ALHImaging", dependencies: ["ALHCore"], path: "Packages/Imaging"),
        .target(name: "ALHMediaIO", dependencies: ["ALHCore"], path: "Packages/MediaIO"),
        .target(name: "ALHPipeline", dependencies: ["ALHCore", "ALHInference", "ALHImaging", "ALHModelStore"], path: "Packages/Pipeline"),

        .target(
            name: "CAlhBridge",
            path: "Sources/CAlhBridge",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .define("ALH_EMBEDDED", to: "1"),
                .unsafeFlags(["-I\(vendorInc)", "-I\(vendorInc)/ncnn", "-I\(packageRoot)/Sources/CAlhBridge", "-Wno-everything"]),
            ],
            cxxSettings: [
                .headerSearchPath("include"),
                .define("ALH_EMBEDDED", to: "1"),
                .unsafeFlags(["-I\(vendorInc)", "-I\(vendorInc)/ncnn", "-I\(packageRoot)/Sources/CAlhBridge", "-Wno-everything", "-fno-rtti"]),
            ],
            linkerSettings: nativeLibs
        ),
        .target(name: "ALHPixel", dependencies: ["ALHCore"], path: "Packages/Pixel"),
        .target(name: "ALHSuperRes", dependencies: ["ALHCore", "ALHPixel", "CAlhBridge"], path: "Packages/SuperRes"),
        .target(name: "ALHVideoIO", dependencies: ["ALHCore", "ALHPixel"], path: "Packages/VideoIO"),
        .target(name: "ALHTimebase", dependencies: ["ALHCore", "ALHPixel", "CAlhBridge"], path: "Packages/Timebase"),
        .target(name: "ALHDedup", dependencies: ["ALHCore", "ALHPixel"], path: "Packages/Dedup"),
        .target(name: "ALHSystem", dependencies: ["ALHCore"], path: "Packages/System"),
        .target(
            name: "ALHVideoPipeline",
            dependencies: ["ALHCore", "ALHPixel", "ALHSuperRes", "ALHVideoIO", "ALHTimebase", "ALHDedup", "CAlhBridge"],
            path: "Packages/VideoPipeline"
        ),

        .testTarget(name: "CAlhBridgeTests", dependencies: ["CAlhBridge"], path: "Tests/CAlhBridgeTests"),
        .testTarget(name: "ALHCoreTests", dependencies: ["ALHCore"], path: "Tests/ALHCoreTests"),
        .testTarget(name: "ALHPixelTests", dependencies: ["ALHPixel"], path: "Tests/ALHPixelTests"),
        .testTarget(name: "ALHSuperResTests", dependencies: ["ALHSuperRes", "CAlhBridge"], path: "Tests/ALHSuperResTests"),
        .testTarget(name: "ALHVideoIOTests", dependencies: ["ALHVideoIO"], path: "Tests/ALHVideoIOTests"),
        .testTarget(name: "ALHTimebaseTests", dependencies: ["ALHTimebase"], path: "Tests/ALHTimebaseTests"),
        .testTarget(name: "ALHDedupTests", dependencies: ["ALHDedup", "ALHTimebase"], path: "Tests/ALHDedupTests"),
        .testTarget(name: "ALHSystemTests", dependencies: ["ALHSystem", "ALHCore"], path: "Tests/ALHSystemTests"),
        .testTarget(
            name: "ALHVideoPipelineTests",
            dependencies: ["ALHVideoPipeline", "ALHCore"],
            path: "Tests/ALHVideoPipelineTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
