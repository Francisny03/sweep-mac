// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sweep",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Crash reports (see CrashReports.swift). Anonymous, and the user can turn them off.
        .package(url: "https://github.com/getsentry/sentry-cocoa.git", from: "9.37.1"),
    ],
    targets: [
        .executableTarget(
            name: "Sweep",
            dependencies: [.product(name: "Sentry", package: "sentry-cocoa")],
            path: "Sources/Sweep",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
