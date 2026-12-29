// swift-tools-version:5.9
import PackageDescription

// Scheduling, naming, backup and audio-sync logic: no Apple media frameworks, so it is testable anywhere.
var targets: [Target] = [
    .target(name: "PixelOps"),
    .target(name: "SermonCore"),
    .testTarget(name: "SermonCoreTests", dependencies: ["SermonCore", "PixelOps"]),
]
var products: [Product] = []

#if os(macOS)
products.append(.executable(name: "SermonRecord", targets: ["SermonRecord"]))
targets += [
    // Objective-C++ wrappers around the Blackmagic DeckLink and NDI SDKs. Both load at run time.
    .target(
        name: "CaptureBridge",
        dependencies: ["PixelOps"],
        cxxSettings: [.headerSearchPath("vendor/decklink"), .headerSearchPath("vendor/ndi")],
        linkerSettings: [
            .linkedFramework("CoreVideo"), .linkedFramework("CoreFoundation"), .linkedFramework("Foundation"),
        ]
    ),
    .target(name: "SermonMedia", dependencies: ["SermonCore", "CaptureBridge", "PixelOps"]),
    .executableTarget(name: "SermonRecord", dependencies: ["SermonCore", "SermonMedia", "CaptureBridge"]),
    .target(name: "NDITestSender", path: "Tests/NDITestSender", cxxSettings: [.headerSearchPath("../../Sources/CaptureBridge/vendor/ndi")]),
    .testTarget(name: "SermonMediaTests", dependencies: ["SermonMedia", "SermonCore", "CaptureBridge", "NDITestSender"]),
    .testTarget(name: "SermonRecordTests", dependencies: ["SermonRecord", "SermonCore", "SermonMedia"]),
]
#endif

let package = Package(
    name: "SermonRecord",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets,
    cxxLanguageStandard: .cxx17
)
