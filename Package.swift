// swift-tools-version:5.9
// 꼴은 Sentry(sentry-cocoa)·Intercom(intercom-ios-sp)의 공개 Swift 패키지와 같습니다: 라이브러리 하나, iOS 전용.
// 개인정보 선언(PrivacyInfo.xcprivacy)은 패키지가 직접 담습니다 — Firebase(firebase-ios-sdk Package.swift)와 같은 resources 줄.
import PackageDescription

let package = Package(
    name: "Issuecat",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "Issuecat", targets: ["Issuecat"]),
    ],
    targets: [
        .target(name: "Issuecat", path: "Sources/Issuecat", resources: [.process("PrivacyInfo.xcprivacy")]),
    ]
)
