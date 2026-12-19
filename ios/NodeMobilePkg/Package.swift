// swift-tools-version:5.9
import PackageDescription

// 内嵌 Node.js 运行时（猫爪源引擎）：官方 nodejs-mobile v18.20.4 iOS 二进制包，
// SPM 按 checksum 下载校验。zip 根目录即 NodeMobile.xcframework。
let package = Package(
    name: "NodeMobilePkg",
    platforms: [.iOS(.v13)],
    products: [
        .library(name: "NodeMobile", targets: ["NodeMobile"])
    ],
    targets: [
        .binaryTarget(
            name: "NodeMobile",
            url: "https://github.com/nodejs-mobile/nodejs-mobile/releases/download/v18.20.4/nodejs-mobile-v18.20.4-ios.zip",
            checksum: "8c5ca3a0d1e38de7f182a5642593e82593b820efd375a14b3ecafc4bcfee620e"
        )
    ]
)
