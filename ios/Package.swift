// swift-tools-version: 5.9
// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import PackageDescription

let package = Package(
    name: "QingTangALH",
    platforms: [.iOS("18.0")],
    products: [
        .library(name: "ALHCore", targets: ["ALHCore"]),
        .library(name: "ALHInference", targets: ["ALHInference"]),
        .library(name: "ALHImaging", targets: ["ALHImaging"]),
        .library(name: "ALHPipeline", targets: ["ALHPipeline"]),
        .library(name: "ALHMediaIO", targets: ["ALHMediaIO"]),
        .library(name: "ALHModelStore", targets: ["ALHModelStore"]),
    ],
    targets: [
        .target(name: "ALHCore", path: "Packages/Core"),
        .target(name: "ALHModelStore", dependencies: ["ALHCore"], path: "Packages/ModelStore"),
        .target(name: "ALHInference", dependencies: ["ALHCore", "ALHModelStore"], path: "Packages/Inference"),
        .target(name: "ALHImaging", dependencies: ["ALHCore"], path: "Packages/Imaging"),
        .target(name: "ALHMediaIO", dependencies: ["ALHCore"], path: "Packages/MediaIO"),
        .target(name: "ALHPipeline", dependencies: ["ALHCore", "ALHInference", "ALHImaging", "ALHModelStore"], path: "Packages/Pipeline"),
    ]
)
