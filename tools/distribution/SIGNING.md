# 구름 미리보기의 배포 서명

로컬 시험에서는 별도 설정 없이 `bash tools/distribution/package.sh`를 사용합니다. 이때 생성되는 임시 서명은 빌드마다 달라질 수 있습니다. macOS의 입력 모니터링에 이전 항목이 이미 켜져 있어도 새 구름이 다시 승인을 요구할 수 있습니다.

## Developer ID로 패키지 만들기

Apple Silicon Mac에 사용할 팀의 Developer ID Application 서명 환경이 이미 준비되어 있어야 합니다. 아래 세 환경 변수를 빌드 환경에서 지정하세요.

| 변수 | 값 |
| --- | --- |
| `GUREUM_SIGNING` | `developer-id` |
| `GUREUM_TEAM_ID` | 대문자와 숫자로 이루어진 10자리 Apple 팀 ID |
| `GUREUM_SIGN_IDENTITY` | Developer ID Application 인증서의 40자리 16진수 지문 |

같은 팀으로 배포한 이전 버전이 있으면 신뢰하는 ZIP을 별도 폴더에 풀고 `GUREUM_PREVIOUS_IMK`를 그 안의 `Gureum.app/Contents/Resources/GureumPreview.app` 절대 경로로 지정하세요. 이 옵션은 새 ZIP에서 추출한 입력기가 이전 입력기의 지정 요구사항을 만족하는지 검사합니다. 임시 서명에서 처음 전환할 때는 이 변수를 설정하지 않습니다. 이 첫 전환에서는 사용자의 재승인이 필요할 수 있습니다.

```sh
set -eu
export GUREUM_SIGNING=developer-id
export GUREUM_TEAM_ID="${GUREUM_TEAM_ID:?Apple team ID required}"
export GUREUM_SIGN_IDENTITY="${GUREUM_SIGN_IDENTITY:?Developer ID Application fingerprint required}"
work=$(mktemp -d /tmp/gureum-build.XXXXXXXX)
bash tools/distribution/package.sh "$work" "$PWD/build/signed-preview"
```

패키지는 프레임워크와 설정 앱, 입력기, 통합 앱 순서로 서명합니다. 배포 서명에는 Hardened Runtime과 보안 타임스탬프를 사용합니다. 서명이 누락되거나 지정한 팀과 다르면 배포 ZIP을 내보내지 않습니다. 앱 식별자는 `org.youknowone.inputmethod.Gureum.preview`를 유지해야 합니다.

이 과정은 공증과 업로드를 수행하지 않습니다. 서명 검사는 사용자 계정의 실제 권한 승인을 보장하지 않으므로 업데이트 시험에서 구름이 보고하는 키보드 연결 상태도 확인하세요.

[Apple TN3127에서 지정 요구사항의 역할 확인하기](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)
