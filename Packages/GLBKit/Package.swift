// swift-tools-version: 6.0
import PackageDescription

// Dependency versions are exact pins; Package.resolved is committed. A bump is its own commit and
// re-runs the hostile-input fixtures (GLBFormatTests, GLBRenderTests).
let package = Package(
    name: "GLBKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "GLBFormat", targets: ["GLBFormat"]),
        .library(name: "GLBRender", targets: ["GLBRender"]),
        .library(name: "GLBUI", targets: ["GLBUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/warrenm/GLTFKit2", exact: "0.5.16"),
        .package(url: "https://github.com/warrenm/DracoSwift", exact: "1.5.9"),
    ],
    targets: [
        // Pure Swift, no RealityKit: the only code that reads model files from disk.
        .target(name: "GLBFormat"),

        // GLTFKit2's RealityKit converter, vendored and patched (see THIRD-PARTY-NOTICES.md).
        // Kept in Swift 5 language mode to keep the diff against upstream small.
        .target(
            name: "GLTFConverter",
            dependencies: ["GLBFormat", .product(name: "GLTFKit2", package: "GLTFKit2")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // Obj-C++ GLTFDracoMeshDecompressor plugin over the Draco library.
        .target(
            name: "GLBDraco",
            dependencies: [
                .product(name: "GLTFKit2", package: "GLTFKit2"),
                .product(name: "DracoSwift", package: "DracoSwift"),
            ]
        ),

        .target(
            name: "GLBRender",
            dependencies: [
                "GLBFormat", "GLTFConverter", "GLBDraco",
                .product(name: "GLTFKit2", package: "GLTFKit2"),
            ],
            resources: [.copy("Resources/Environment")]
        ),

        .target(name: "GLBUI", dependencies: ["GLBFormat", "GLBRender"]),

        .testTarget(name: "GLBFormatTests", dependencies: ["GLBFormat"]),
        .testTarget(name: "GLBRenderTests",
                    dependencies: ["GLBRender", "GLBFormat", "GLTFConverter", "GLBDraco", "GLBDracoTestSupport",
                                   .product(name: "GLTFKit2", package: "GLTFKit2")],
                    resources: [.copy("Fixtures")]),
        // Test-only: Draco's encoder, so the decoder plugin is tested against real encoder output.
        .target(name: "GLBDracoTestSupport",
                dependencies: [.product(name: "DracoSwift", package: "DracoSwift")],
                path: "Tests/GLBDracoTestSupport"),
        .testTarget(name: "GLBUITests", dependencies: ["GLBUI", "GLBRender", "GLBFormat"]),
    ],
    cxxLanguageStandard: .cxx17
)
