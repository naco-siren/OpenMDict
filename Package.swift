// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenMDict",
    platforms: [
        .macOS(.v12),
        .iOS(.v15)
    ],
    products: [
        .library(name: "OpenMDict", targets: ["OpenMDict"]),
        .library(name: "OpenMDictKit", targets: ["OpenMDictKit"]),
        .library(name: "PadReaderCore", targets: ["PadReaderCore"]),
        .library(name: "PadReaderData", targets: ["PadReaderData"]),
        .library(name: "PadReaderUI", targets: ["PadReaderUI"]),
        .executable(name: "openmdict", targets: ["OpenMDictCLI"]),
        .executable(name: "openmdict-bench", targets: ["OpenMDictBench"])
    ],
    targets: [
        // ── PadReader framework ────────────────────────────────────────────
        // Format-neutral building blocks for an offline reference reader:
        // a library of content sources, keyword lookup, and HTML pages in a
        // web view. Nothing here may know about any particular content
        // format or product; `NeutralityTests` enforces the vocabulary.

        // Models, policies and file utilities (Foundation only).
        .target(
            name: "PadReaderCore",
            path: "Sources/PadReaderCore"
        ),

        // Stores for what the user keeps, on the app's own Core Data stack.
        .target(
            name: "PadReaderData",
            dependencies: ["PadReaderCore"],
            path: "Sources/PadReaderData"
        ),

        // UIKit / WebKit layer. It reads the framework's stores for the
        // default list providers. It enables the same upcoming features as
        // the app's approachable-concurrency setting, so async code and
        // conformances in UI types keep one meaning on both sides of the
        // package boundary. Types still state `@MainActor` explicitly.
        .target(
            name: "PadReaderUI",
            dependencies: ["PadReaderCore", "PadReaderData"],
            path: "Sources/PadReaderUI",
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances")
            ]
        ),

        // ── MDict ───────────────────────────────────────────────────────
        // Core parsing library (platform-agnostic, pure Swift)
        .target(
            name: "OpenMDict",
            path: "Sources/OpenMDict"
        ),
        
        // ViewModel layer for iOS/macOS
        .target(
            name: "OpenMDictKit",
            dependencies: ["OpenMDict"],
            path: "Sources/OpenMDictKit"
        ),
        
        // CLI tool — depends on OpenMDict core only. Per the three-layer
        // architecture (Core / Kit / App), the CLI is a test + dev tool
        // for the core lib and must not pull in Kit's UI-focused
        // ViewModels. M15 Phase 3's article-embedding code lives in
        // `Sources/OpenMDict/Semantic/ArticleEmbed/` (alongside the
        // MDX parser) precisely so the CLI can use it without crossing
        // layers; CoreML / Accelerate are Apple-platform-wide
        // frameworks (not GUI-only like UIKit), so they're acceptable
        // in the core lib.
        .executableTarget(
            name: "OpenMDictCLI",
            dependencies: ["OpenMDict"],
            path: "Apps/CLI"
        ),

        // Performance benchmark tool (sidecar index A/B)
        .executableTarget(
            name: "OpenMDictBench",
            dependencies: ["OpenMDict"],
            path: "Apps/Bench"
        ),
        
        // Tests
        .testTarget(
            name: "PadReaderCoreTests",
            dependencies: ["PadReaderCore"],
            path: "Tests/PadReaderCoreTests"
        ),

        .testTarget(
            name: "PadReaderDataTests",
            dependencies: ["PadReaderData"],
            path: "Tests/PadReaderDataTests"
        ),

        .testTarget(
            name: "PadReaderUITests",
            dependencies: ["PadReaderCore", "PadReaderData", "PadReaderUI"],
            path: "Tests/PadReaderUITests"
        ),

        // Every suite that opens a dictionary, those of the view models
        // included: they share the parser's process-wide cache state, so one
        // target runs them in turn (see SidecarCacheSuites.swift).
        .testTarget(
            name: "OpenMDictTests",
            dependencies: ["OpenMDict", "OpenMDictKit"],
            path: "Tests/OpenMDictTests"
        ),

        // Kit tests: pure sync/reconciliation policies plus the Core Data
        // persistent-history mechanics the iOS app's CloudKit code relies on.
        .testTarget(
            name: "OpenMDictKitTests",
            dependencies: ["OpenMDictKit"],
            path: "Tests/OpenMDictKitTests"
        )
    ]
)
