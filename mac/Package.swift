// swift-tools-version: 5.9
// macOS 마크다운 스티커 메모앱 Swift Package 설정 파일입니다.
import PackageDescription

let package = Package(
    name: "MemoApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MemoApp", targets: ["MemoApp"])
    ],
    targets: [
        .target(
            name: "MemoAppCore",
            path: "Sources/MemoAppCore"
        ),
        .executableTarget(
            name: "MemoApp",
            dependencies: ["MemoAppCore"],
            path: "Sources/MemoApp",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "MemoAppTests",
            dependencies: ["MemoAppCore"],
            path: "Tests/MemoAppTests"
        )
    ]
)
