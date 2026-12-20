// swift-tools-version: 6.0
// ci-runner: the menu bar app that runs the raumlabs CI runner (../runner-loop.sh) and shows this Mac's
// usage and any status file a script or tool writes, and civm, the tool that pulls, clones and runs the
// job VMs. Build and install with ./build.sh.
import PackageDescription

let package = Package(
    name: "CIRunner",
    platforms: [.macOS(.v14)],
    targets: [
        // What the menu shows for a given state, and the files it reads: no AppKit, so it is tested.
        .target(name: "RunnerCore"),
        .executableTarget(name: "CIRunner", dependencies: ["RunnerCore"]),
        // VMs with Apple's Virtualization framework: images, clones, running, commands over SSH.
        .target(name: "VMKit"),
        .executableTarget(name: "civm", dependencies: ["VMKit"]),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
        .testTarget(name: "VMKitTests", dependencies: ["VMKit"]),
    ],
    swiftLanguageModes: [.v5]
)
