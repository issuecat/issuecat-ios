// swift-tools-version:5.9
// 꼴은 Sentry(sentry-cocoa)·Intercom(intercom-ios-sp)의 공개 Swift 패키지와 같습니다: 라이브러리 하나, iOS 전용.
import PackageDescription

let package = Package(
    name: "Issuecat",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "Issuecat", targets: ["Issuecat"]),
    ],
    targets: [
        .target(name: "Issuecat", path: "Sources/Issuecat"),
    ]
)
