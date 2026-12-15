// swift-tools-version: 6.0

import PackageDescription

/// The platforms without Apple's frameworks, where core brings its own.
let offApple: [Platform] = [.linux, .android, .windows]

/// CryptoKit's API, from swift-crypto, where there is no CryptoKit.
let crypto: Target.Dependency = .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: offApple))

let package = Package(
    name: "lamp-bible-core",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "LampCore", targets: ["LampCore"]),
        .library(name: "LampModuleKit", targets: ["LampModuleKit"]),
        // SwiftUI stays out of LampCore: the module CLI and the MCP server link
        // it headlessly and must not pull in a UI framework.
        .library(name: "LampPresentationUI", targets: ["LampPresentationUI"]),
        // Apple Intelligence stays out of LampCore for the same reason: the
        // apps ask the on-device model, the headless tools never do.
        .library(name: "LampIntelligence", targets: ["LampIntelligence"]),
        .executable(name: "lamp-module", targets: ["LampModuleCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "6.29.3"),
        // Apple's cmark-gfm wrapper. Core reads Markdown in several
        // places — where the assistant's marks may be placed, what a
        // clear may reach, how a document is drawn — and every reader
        // was written by hand against the cases we happened to meet.
        // Six rounds of review found six ways one of them took in a
        // delimiter belonging to text the writer never selected. The
        // rule behind all of them is CommonMark's, so core reads
        // Markdown with a CommonMark parser.
        .package(url: "https://github.com/swiftlang/swift-markdown", exact: "0.9.0"),
        // CryptoKit's API where there is no CryptoKit. Linked only off Apple,
        // and pinned exactly: a published digest or a paired device's keys
        // must come out the same on every platform.
        .package(url: "https://github.com/apple/swift-crypto", exact: "5.2.0"),
    ],
    targets: [
        .target(
            name: "LampModuleKit",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                crypto,
                // Apple platforms deflate through Compression; everywhere
                // else through core's own zlib, at the same settings, so a
                // published file has the same bytes on every device.
                .target(name: "LampDeflate", condition: .when(platforms: offApple)),
            ]
        ),
        // zlib 1.3.1 with its symbols prefixed, so it never collides with
        // the zlib a process already links. `Z_PREFIX` leaves `z_errmsg`,
        // already `z_`, under the name a stock zlib gives it, so it is
        // renamed here: beside a static stock zlib the two would not link.
        .target(
            name: "CLampZlib",
            exclude: ["LICENSE", "README.md"],
            cSettings: [.define("Z_PREFIX"), .define("z_errmsg", to: "z_lamp_errmsg")]
        ),
        .target(
            name: "LampDeflate",
            dependencies: ["CLampZlib"]
        ),
        .target(
            name: "LampCore",
            dependencies: [
                "LampModuleKit",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Markdown", package: "swift-markdown"),
                crypto,
            ],
            // The places a map can name (`LampMapPlaces`).
            resources: [.copy("Resources/Maps")]
        ),
        .target(
            name: "LampPresentationUI",
            dependencies: ["LampCore"],
            // A map's land, water and relief (`LampMapShapes`).
            resources: [.copy("Resources/Maps")]
        ),
        .target(
            name: "LampIntelligence",
            dependencies: ["LampCore", "LampModuleKit"]
        ),
        .executableTarget(
            name: "LampModuleCLI",
            dependencies: [
                "LampCore",
                "LampModuleKit",
            ]
        ),
        .target(name: "LampTestSupport"),
        .testTarget(
            name: "LampModuleKitTests",
            dependencies: [
                // Linked on the Mac too, so its bytes are checked against
                // Apple's encoder. Listed before LampModuleKit, whose edge
                // to it is off Apple only: listed after, the Mac's test
                // build neither built nor linked it.
                "LampDeflate",
                "LampModuleKit",
                "LampTestSupport",
                .product(name: "GRDB", package: "GRDB.swift"),
                crypto,
            ]
        ),
        .testTarget(
            name: "LampPresentationUITests",
            dependencies: [
                "LampPresentationUI",
                "LampCore",
            ]
        ),
        .testTarget(
            name: "LampIntelligenceTests",
            dependencies: ["LampIntelligence", "LampCore"]
        ),
        .testTarget(
            name: "LampCoreTests",
            dependencies: [
                "LampCore",
                "LampModuleKit",
                "LampTestSupport",
                .product(name: "GRDB", package: "GRDB.swift"),
                crypto,
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
