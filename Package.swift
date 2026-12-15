// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vane",
    platforms: [.macOS("15.4")],
    products: [
        .executable(name: "Vane", targets: ["VaneApp"]),
    ],
    targets: [
        .executableTarget(
            name: "VaneApp",
            dependencies: ["BrowserCore", "WebEngine", "ContentBlocking", "Persistence", "Search", "Credentials", "ChromeUI", "BrowserImport"]
        ),
        .target(name: "BrowserCore"),
        .target(
            name: "WebEngine",
            dependencies: ["BrowserCore", "ContentBlocking", "Credentials"],
            exclude: ["Extensions/INTEGRATION.md"],
            resources: [.copy("Resources/js")]
        ),
        .target(
            name: "ContentBlocking",
            resources: [.copy("Resources/lists")]
        ),
        .target(name: "Persistence", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "Search", dependencies: ["Persistence", "BrowserCore"]),
        // Argon2 (Vane Pass) is ~100x slower unoptimized; debug builds would take seconds to unlock.
        .target(name: "Credentials", swiftSettings: [.unsafeFlags(["-O"])]),
        .target(name: "BrowserImport", dependencies: ["Persistence", "Credentials"]),
        .target(name: "ChromeUI", dependencies: ["BrowserCore", "Search"]),

        .testTarget(name: "BrowserCoreTests", dependencies: ["BrowserCore"]),
        .testTarget(name: "SearchTests", dependencies: ["Search", "Persistence"]),
        .testTarget(name: "PersistenceTests", dependencies: ["Persistence"]),
        .testTarget(name: "ContentBlockingTests", dependencies: ["ContentBlocking"]),
        .testTarget(name: "BrowserImportTests", dependencies: ["BrowserImport", "Persistence", "Credentials"]),
        .testTarget(name: "WebEngineTests", dependencies: ["WebEngine"]),
        .testTarget(name: "CredentialsTests", dependencies: ["Credentials"]),
    ]
)
