# 구름 창별 포커스 시험

먼저 창을 띄우지 않고 입력기의 창 번호 조회를 확인할 수 있다. 앞쪽에 있는 대상 창의 번호가 없거나 0, 음수, 소수, 범위 초과인 경우 조회 결과가 비어 있어야 한다. 다른 앱의 창, 투명한 창과 다른 레이어는 건너뛴다.

```sh
dir=$(mktemp -d /tmp/gureum-window-number.XXXXXXXX)
swiftc -swift-version 5 OSXCore/WindowModePolicy.swift OSXCore/FrontWindow.swift \
  tools/window-check/main.swift -o "$dir/window-check"
"$dir/window-check" --id-tests
```

macOS 14 이상 Apple Silicon Mac에서, 포크의 소스 저장소 루트를 기준으로 실행한다. 일반 사용 중 포커스를 빼앗지 않도록 전용 시험 세션을 권장한다. 실행 프로그램은 자신의 창 세 개를 잠시 보여 주고 닫는다.

```sh
dir=$(mktemp -d /tmp/gureum-window-check.XXXXXXXX)
bash tools/window-check/probe.sh "$dir"
```

동일 제목의 NSWindow 세 개와 NSTextView 네 개로 12번 이동한다. 각 이동에서 입력 초점(first responder)을 검사하고, 해당 창 객체의 식별자를 실제 WindowModePolicy에 전달한다. 새 창, 같은 창 안의 입력 칸 이동, 기존 창 복원, 앱별 규칙, 창 기록 삭제를 검사한다. 언어는 시험 프로세스의 변수로만 반영한다. 키를 전송하거나 시스템 입력 소스를 변경하지 않는다.

- `window`는 각 입력 칸의 포커스와 정책 결과를 표시한다. 전부 통과하면 24건이다.
- `window-key`는 실제 앱의 키 윈도우가 의도와 일치한 횟수다. 창 활성화가 제한된 환경이라면 불완전한 시스템 포커스 검증을 SKIP으로 표시한다.
- `window-cg`는 입력기 본체의 FrontWindow로 자기 PID의 전면 창을 조회한 결과다. 화면 갱신이 늦으면 25ms 간격으로 최대 10회 더 확인한다. NSWindow.windowNumber와 다르면 실패다. 창 목록에서 후보를 찾을 수 없을 때만 SKIP으로 기록하고 AppKit의 창 번호를 사용해 나머지 정책 시험을 수행한다.
- `window-process`는 별도 프로세스에서 시험 앱의 번들 ID와 실제 전면 앱을 대조하고 PID와 창 번호가 모두 일치하는지 확인한다. 다른 앱 ID를 전달하면 선택되지 않아야 한다.
- 종료 코드 1은 검사 실패, 2는 잘못된 인자다. 0이어도 SKIP은 통과에 포함하지 않는다. 실제 IMK 처리와 다른 앱의 첫 글자 입력은 별도로 확인해야 한다.

## 입력 엔진 비교

아래 명령은 사용 중인 앱에 키를 보내지 않지만 시험용 창이 전면에 나타납니다. 전용 로그인 세션이나 macOS CI에서 저장소 루트를 기준으로 실행합니다.

```sh
set -eu
work=$(mktemp -d /tmp/gureum-windows.XXXXXXXX)
mkdir "$work/old"
git archive c23cdefda280a99ba1f88389eff7fb7db2656d03 OSXCore | tar -xf - -C "$work/old"
bash tools/distribution/package.sh "$work/deps" "$work/out"
bash tools/window-check/compare.sh "$work/deps" "$work/old/OSXCore"
```

`compare.sh`는 위 창 번호 시험에 이어 두 소스 트리의 이벤트 처리기와 한글 합성기를 빌드합니다. 같은 창과 다른 입력 칸을 오가면서 macOS가 특정 모드를 보고하는 상황을 재현합니다. `--windows` 시험은 각 버전에서 20개 조건을 20회씩 반복합니다. 각 입력 결과는 문자열 전체, 최종 자판, 미확정 조합 여부 세 가지가 모두 기대와 일치해야 통과합니다. `previous-focus.tsv`와 `candidate-focus.tsv`에 조건별 결과가 남습니다. 이전 버전은 유효한 번호로 400건을 끝낸 경우에만 정책 차이를 허용합니다. 창 번호가 유효하지 않으면 두 버전 모두 `FAILED`와 종료 코드 2로 비교를 중단합니다. 양쪽 엔진에서 기존 16개 항목과 일반 전환 100회도 별도로 확인합니다.

## 창 공유 표시가 나타나는 경우

macOS 27.3.1에서 창 공유 시 제목 막대 위의 66×20 표시창에 별도 창 번호가 부여되는 경우를 관측했습니다. 표시창이 사라졌다가 다시 생기면 같은 편집 창에서도 그 번호가 달라질 수 있습니다. 같은 프로세스의 다음 일반 창 왼쪽 위에서 가로·세로 각각 6포인트 안쪽에 있는 경우만 그 창의 일부로 처리합니다. 측정하지 않은 다른 크기의 표시창은 일반 창으로 처리합니다. `--id-tests`는 ID 변경, 두 개의 표시창, 별도 소형 창, 위치 불일치와 잘못된 번호도 검사합니다.
