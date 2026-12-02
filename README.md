# Issuecat for iOS

앱 안에서 고객이 문의·문제 신고를 보내고 운영자의 답을 받는 Issuecat 문의 창입니다. 창은 Issuecat이 웹으로 제공하므로, 앱은 한 줄로 열기만 합니다. iOS 15 이상, UIKit·SwiftUI 모두 됩니다.

## 설치

Xcode에서 File → Add Package Dependencies… 를 열고 아래 주소를 넣습니다.

```
https://github.com/issuecat/issuecat-ios
```

Package.swift를 쓰는 경우:

```swift
.package(url: "https://github.com/issuecat/issuecat-ios", from: "1.2.0")
```

타깃의 dependencies에는 `.product(name: "Issuecat", package: "issuecat-ios")`를 넣습니다.

GitHub에 닿지 못할 때(사내망 등)는 Issuecat이 같은 판을 직접 내주는 주소를 씁니다: `https://issuecat.com/sdk/issuecat-ios.git`

## 사용

```swift
import Issuecat

// 앱이 켜질 때 한 번
Issuecat.configure(installKey: "INSTALL_KEY")

// 「문의하기」 단추에서
Issuecat.open()
```

## 흔들어 신고 (기본으로 켜짐)

configure를 부르면 휴대폰을 흔들 때 신고 창이 지금 화면 그림을 싣고 열립니다(`Issuecat.open(kind: "report")`와 같음, 1초에 한 번). 시스템 흔들기라 시뮬레이터의 Device › Shake에서도 열립니다. 끄려면 `Issuecat.configure(installKey: "INSTALL_KEY", shake: false)`입니다.

설치키는 Issuecat 운영 화면의 설정에서 확인합니다. 자세한 설치 순서(로그인한 사람 잇기·답 푸시·시험 문의 확인)는 https://issuecat.com/install/mobile/ios 에 있습니다.

## 들어 있는 것

| 파일 | 하는 일 |
| --- | --- |
| `Issuecat` | 문의 창 열기 (`Issuecat.open()`) |
| `IssuecatUsage` | 앱 이용 기록 보내기 |
| `IssuecatReplay` | (선택) 앱 화면 녹화 |
| `IssuecatReport` | 앱이 문제 신고 창을 직접 그릴 때 신고 보내기 |
| `IssuecatInbox` | 앱이 직접 그릴 때 운영자 답 읽기·답장 |
| `IssuecatPush` | 답 푸시용 기기 토큰 등록 |

보통은 `Issuecat`만 씁니다. 나머지는 필요할 때 가져다 씁니다.

## 새 판 받기

Xcode의 Package Dependencies에서 Update to Latest Package Versions 를 누르거나, Package.swift의 판 번호를 올립니다.

## 라이선스

MIT. © JOJI COMPANY
