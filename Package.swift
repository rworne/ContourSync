// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ContourCore", platforms: [.iOS(.v17), .macOS(.v13)], products: [.library(name: "ContourCore", targets: ["ContourCore"])], targets: [.target(name: "ContourCore", path: "Core", linkerSettings: [.linkedLibrary("sqlite3")]), .testTarget(name: "ContourCoreTests", dependencies: ["ContourCore"], path: "Tests/ContourCoreTests")])
