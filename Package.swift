// swift-tools-version: 6.2
import PackageDescription

// CLT-only machine: Testing.framework ships with the Command Line Tools but
// sits outside the default search paths.
let testingFrameworksPath = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
// Testing.framework loads @rpath/lib_TestingInterop.dylib from here at runtime.
let testingLibPath = "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

let package = Package(
    name: "Cadence",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "CadenceKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Cadence",
            dependencies: ["CadenceKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Target is CadenceCLI, not "cadence": APFS is case-insensitive, so
        // Sources/cadence would collide with Sources/Cadence. build.sh installs
        // the produced binary under the name `cadence`.
        .executableTarget(
            name: "CadenceCLI",
            dependencies: ["CadenceKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Test host: CLT-only machines lack the xctest runner, so `swift test`
        // silently runs nothing. This executable hosts swift-testing instead.
        // Run the suite with: swift run CadenceTests
        .executableTarget(
            name: "CadenceTests",
            dependencies: ["CadenceKit"],
            path: "Tests/CadenceKitTests",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-F", testingFrameworksPath]),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-F", testingFrameworksPath,
                    "-Xlinker", "-rpath", "-Xlinker", testingFrameworksPath,
                    "-Xlinker", "-rpath", "-Xlinker", testingLibPath,
                ])
            ]
        ),
    ]
)
