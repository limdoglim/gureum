# 구름 창별 포커스 시험

macOS 14 이상 Apple Silicon Mac에서, 포크의 소스 저장소 루트를 기준으로 실행한다. 일반 사용 중 포커스를 빼앗지 않도록 전용 시험 세션을 권장한다. 실행 프로그램은 자신의 창 세 개를 잠시 보여 주고 닫는다.

```sh
dir=$(mktemp -d /tmp/gureum-window-check.XXXXXXXX)
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O \
  OSXCore/WindowModePolicy.swift OSXCore/FrontWindow.swift tools/window-check/main.swift -o "$dir/window-check"
"$dir/window-check" --self-test
```

동일 제목의 NSWindow 세 개와 NSTextView 네 개로 12번 이동한다. 각 이동에서 입력 초점(first responder)을 검사하고, 해당 창 객체의 식별자를 실제 WindowModePolicy에 전달한다. 새 창, 같은 창 안의 입력 칸 이동, 기존 창 복원, 앱별 규칙, 창 기록 삭제를 검사한다. 언어는 시험 프로세스의 변수로만 반영한다. 키를 전송하거나 시스템 입력 소스를 변경하지 않는다.

- `window`는 각 입력 칸의 포커스와 정책 결과를 표시한다. 전부 통과하면 24건이다.
- `window-key`는 실제 앱의 키 윈도우가 의도와 일치한 횟수다. 창 활성화가 제한된 환경이라면 불완전한 시스템 포커스 검증을 SKIP으로 표시한다.
- `window-cg`는 입력기 본체의 FrontWindow로 자기 PID의 전면 창을 조회한 결과다. 화면 갱신이 늦으면 25ms 간격으로 최대 10회 더 확인한다. NSWindow.windowNumber와 다르면 실패다. 창 목록에서 후보를 찾을 수 없을 때만 SKIP으로 기록하고 AppKit의 창 번호를 사용해 나머지 정책 시험을 수행한다.
- 종료 코드 1은 검사 실패, 2는 잘못된 인자다. 0이어도 SKIP은 통과에 포함하지 않는다. 실제 IMK 처리와 다른 앱의 첫 글자 입력은 별도로 확인해야 한다.
