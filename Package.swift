// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "WorkflowStudio",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WorkflowStudio", resources: [.copy("Resources")])
    ]
)
