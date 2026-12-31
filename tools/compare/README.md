# macOS 동일 프로세스 한영 전환 시험

저장소 루트에서 Command Line Tools와 Python 3를 사용한다. 로컬 설치본의 프레임워크를 공유한 원시험을 재현하려면 아래에서 `FRAMEWORKS` 설정을 생략한다. 기본 경로는 `/Library/Input Methods/Gureum.app/Contents/Frameworks`다. 아래 예시는 배포본처럼 고정한 소스에서 프레임워크를 새로 만든다.

```sh
set -eu
work=$(mktemp -d /tmp/gureum-compare.XXXXXXXX)
git archive 46c62e51a311c89ee084ce14eb8071b6d81f765d OSXCore | tar -x -C "$work"
bash tools/compare/deps.sh "$work"
bash tools/distribution/hangul.sh "$work"
export FRAMEWORKS="$work/Frameworks"
bash tools/compare/build.sh "$work" original "$work/OSXCore"
bash tools/compare/build.sh "$work" improved "$PWD/OSXCore"
"$work/original" 1000 > "$work/baseline.tsv" 2> "$work/baseline.log"
"$work/improved" 1000 > "$work/improved.tsv" 2> "$work/improved.log"
```

1부터 1000 사이의 인자가 간격별·방향별 반복 수다. 실행 전 `export GUREUM_COMMON_MARK=1`을 설정하고 두 버전을 다시 빌드하면 양쪽에서 같은 NSTextView 갱신 코드를 사용한다. 로그에는 시험용 입력 소스 변경이 출력된다. 설정은 별도의 임시 도메인에 넣었다가 지운다. 실제 시스템 입력 소스를 변경하거나 다른 앱에 문자를 전송하지 않는다.

[결과와 TSV 형식](../../docs/ime-stability/README.md)에서 판정 기준, 재현한 순서와 한계를 확인할 수 있다.

## 메뉴 막대의 자판과 실제 입력 비교

위에서 `work`와 `FRAMEWORKS`를 준비한 다음 저장소 루트에서 실행한다. 미리보기 5의 코어와 현재 코어에 같은 모의 입력 소스와 `NSTextView` 클라이언트를 붙인다. 전환 알림을 지연하거나 빠뜨린 뒤 `gks`를 입력해 두벌식에서는 ‘한’, 쿼티에서는 ‘gks’가 남는지, 조합과 최종 자판이 올바른지 확인한다. 시스템 자판이나 물리 키보드는 조작하지 않는다.

```sh
mkdir -p "$work/preview5"
git archive 877cecfafb7c5b2e8dd5c44773076910c36db88a OSXCore | tar -x -C "$work/preview5"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" before "$work/preview5/OSXCore"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" after "$PWD/OSXCore"
"$work/before" --selection || echo '미리보기 5 결과를 확인하세요'
"$work/after" --selection
```

각 시나리오를 30회 반복하며 하나라도 실패하면 종료 코드 1을 반환한다. 아래 수치는 알림 순서를 고정한 재현 시험 결과다. 일상 사용 중 오류 발생 확률은 이 시험으로 알 수 없다.

| 확인한 조건 | 미리보기 5 | 미리보기 6 |
| --- | ---: | ---: |
| 같은 창에서 전환, 창 자동 전환 끄기, 앱별 자동 전환 끄기 | 0/90 | 90/90 |
| 뒤늦은 이전 자판 알림, 조합 중 전환, 빠른 왕복 | 0/90 | 90/90 |
| 메뉴 전환, Shift + Space 직후 다른 전환 | 0/60 | 60/60 |
| ABC 유지, Shift + Space 직후 시스템 응답 지연 | 60/60 | 60/60 |

### 미리보기 6과 7의 Caps Lock 비교

두 버전에 같은 `SelectionCases.swift`를 연결합니다. 아래 시험은 물리 키가 눌려 있는 동안 시스템에서 받은 대문자 상태가 누르기 직전과 다르다고 가정합니다. `PreviewCaps`를 대신하는 모의 객체에 직전 상태를 지정하고, 실제 입력 처리 코드가 그 상태를 사용하는지 검사합니다. 미리보기 6은 이 정보를 사용하지 않습니다.

| 조건 | 미리보기 6 | 미리보기 7 |
| --- | ---: | ---: |
| 잠금이 꺼져 있었지만 입력 이벤트에는 켜졌다고 표시됨. 기대 결과 `gks` | 0/30 | 30/30 |
| 잠금이 켜져 있었지만 입력 이벤트에는 꺼졌다고 표시됨. 기대 결과 `GKS` | 0/30 | 30/30 |
| 기존 자판 선택 회귀 시험 10종 | 300/300 | 300/300 |

```sh
mkdir -p "$work/preview6"
git archive ba29a9a OSXCore | tar -x -C "$work/preview6"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" before-hold "$work/preview6/OSXCore"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" after-hold "$PWD/OSXCore"
"$work/before-hold" --selection || echo 'lost-lock과 unwanted-lock 결과를 확인하세요'
"$work/after-hold" --selection
```

패키지의 입력기 자체 검사에는 0.5초 경계와 창 전환, 보안 입력, 타이머와 키를 떼는 순서 등을 검사하는 724개 사례가 포함됩니다. 이 시험에서는 실제 키보드의 잠금을 바꾸지 않습니다. 따로 각 기기에서 짧게 눌러 한영 전환, 길게 눌러 원래 자판 복귀와 대문자 입력, 다시 길게 눌러 소문자 입력을 확인해야 합니다.

### 창별 복원 시험에서 창 번호 구분하기

`"$work/after" --windows`를 실행하면 첫 세 창의 실제 `NSWindow.windowNumber`를 표시한다. 세 번호가 모두 0인 격리 환경에서는 같은 앱의 창 두 개를 구분할 수 없다. 이 환경에서 두 버전 모두 340/400이었고, `"$work/after" --windows-synthetic`로 각 창에 별도의 시험 번호를 지정하면 두 버전 모두 400/400이었다. 이 대조 시험은 창별 정책만 검증한다. 실제 창 식별은 서로 다른 유효한 창 번호가 표시되는 환경에서 별도로 확인한다.
