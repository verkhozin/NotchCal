// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CalendarFrame",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "CalendarFrame")
    ]
)
