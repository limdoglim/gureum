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

- `"$work/after" --windows-synthetic`은 화면에 창을 띄우지 않고 창마다 고유한 시험 번호를 지정한다. 창별 규칙과 입력 결과를 검증한다.
- `"$work/after" --windows`는 실제 창을 전면에 띄우므로 전용 macOS 시험 세션에서 실행한다. 매 라운드마다 세 창의 `NSWindow.windowNumber`를 확인한다. 0, 음수, 중복, 범위를 벗어난 번호가 있으면 해당 창을 등록하기 전에 중단한다. 시험 도중 번호가 바뀌어도 실패한다. 다른 번호로 대체하지 않는다.
- 20개 조건을 20회씩 모두 통과하면 `focus-total 400 400`, `window-result … PASS`와 종료 코드 0이 나온다. 입력 결과가 다르면 `FAILED`와 종료 코드 1이 나온다. 창 번호가 유효하지 않으면 `window-ids … FAILED`, `window-result … FAILED`와 종료 코드 2가 나오며 입력 성적을 집계하지 않는다. 이때 합성 번호 시험이 통과하더라도 실제 창 식별은 미검증이다.

창 번호를 얻지 못한 경우 입력기는 같은 앱의 뒤쪽 창에 저장한 자판을 가져오지 않는다. [창 조회 시험](../window-check/README.md)에서 창 목록에 잘못된 번호를 넣어 이 동작을 확인할 수 있다.

## 미리보기 9 이후 첫 입력 비교

2027-01-01에 Apple Silicon, macOS 27.3.1에서 `ec0d2cb`의 코어와 이 변경을 같은 시험 코드로 빌드했다. 위 미리보기 5~7의 수치는 당시 시험 묶음의 기록이다. 아래 시험에는 추가한 시나리오와 입력 소스 응답 모의가 포함된다.

### 재현 순서

1. 두벌식에서 Shift + Space로 쿼티를 요청한다. 모의 TIS와 IMK의 `setValue`가 모두 쿼티를 보고하도록 한다.
2. 150ms 이내에 모의 문서 복원으로 TIS만 두벌식으로 바꾼다. 물리 Caps Lock 전환 횟수는 그대로 둔다.
3. 첫 키부터 `gks`와 공백을 입력한다. `ack-document-on`의 첫 `g`에서 기존 코어는 두벌식 ID를 읽고도 `RomanComposer`를 유지해 `gks`가 남았다. 수정본은 `HangulComposer`로 ‘ㅎ’을 조합하고 ‘한’을 확정했다. 두 버전의 기대 결과 통과 횟수는 각각 0/30, 30/30이다.
4. 복원 단계를 생략한 `ack-document-off`는 두 버전 모두 30/30회 영문을 유지했다. 반대로 두벌식 선택 직후 쿼티로 돌아오는 `ack-reverse`는 0/30에서 30/30으로 바뀌었다.

이전 코어는 단축키나 창 복원 요청이 이미 반영돼도 다음 키까지 대기를 유지할 수 있었다. 수정본은 명시적 단축키의 대기를 같은 창과 같은 전환 세대로 한정하고 TIS 반영, 포커스 이탈, 외부 입력 소스 또는 보안 입력에서 정리한다. 첫 번째 요청의 응답이 남아 있는 빠른 두 번 전환도 따로 검사한다. 창 복원 시 이미 선택된 모드의 중복 요청을 피하고 실제 선택에 맞춰 조합기를 동기화한다.

### 실행 방법

위의 의존성 준비 단계까지 마친 뒤 저장소 루트에서 실행한다. 각 시나리오의 첫 회에만 모의 자판 ID, 조합기 종류와 합성 결과 분류를 출력한다. 시험 대상 입력기는 설치하지 않는다.

```sh
mkdir -p "$work/preview9"
git archive ec0d2cb OSXCore | tar -x -C "$work/preview9"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" baseline9 "$work/preview9/OSXCore"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" candidate9 "$PWD/OSXCore"
"$work/baseline9" --selection || echo '기존 버전의 시나리오별 실패 확인'
"$work/candidate9" --selection
"$work/baseline9" --windows-synthetic || test "$?" = 1
"$work/candidate9" --windows-synthetic
"$work/baseline9" 100
"$work/candidate9" 100
python3 -B IntegrationTests/InstalledPreview/test_observations.py
# 아래 두 명령은 전용 GUI 시험 세션에서만 실행한다.
"$work/baseline9" --windows || test "$?" = 1
"$work/candidate9" --windows
```

| 검사 | 기존 코어 | 수정 코어 |
| --- | ---: | ---: |
| 첫 입력·전환 47개 시나리오 × 30회 | 750/1,410 | 1,410/1,410 |
| 고유한 시험 창 번호와 모의 자판 응답 | 340/400 | 400/400 |
| 격리 환경의 실제 창 번호가 모두 0인 경우 | 시험 실패 (종료 2) | 시험 실패 (종료 2) |
| 일반 전환 0·5·10·20·50ms, 양방향 | 1,000/1,000 | 1,000/1,000 |
| 기존 조합·편집 검사 | 16/16 | 16/16 |

- 실제 `NSTextView`, 입력 이벤트 처리기와 한글 합성기를 사용한다. 창·앱 식별자, 문서 복원 유무에 따른 알림 순서, TIS, Secure Input과 Caps Lock 신호는 모의한다. 고장 상태를 직접 주입하는 조합기 검사도 포함한다. 통과 비율로 일상 사용 중 오류 빈도를 추정할 수 없다.
- 번호 검사를 추가하기 전에는 세 창의 번호가 모두 0인 실행도 320/400과 340/400으로 집계했다. 같은 앱의 두 창이 하나의 기록을 공유했으므로 이 수치로 실제 창 복원을 평가할 수 없다. 현재 시험기는 이 조건에서 종료 코드 2로 실패한다.
- `newKorean`의 새 창과 수동 영문 선택 후 복귀, Jump에서 돌아오는 창 순서, Esc 로마자 전환 켬·끔, 지연 통지, ABC와 보안 입력을 분리한다. 실제 전환이 글자 중간에 일어나면 그 시점부터 새 자판을 따른다. 이미 입력한 문자를 다시 보내지 않는다.
- 패키지 자체 시험은 입력 소스 ID와 아이콘 파일의 연결을 확인한다. 실제 메뉴 화면이나 장애 발생 시점의 TIS는 확인할 수 없다. 실제 GUI의 소스·모드와 첫 합성 키는 [일회용 설치 시험](../../IntegrationTests/InstalledPreview/README.md)에서 별도로 측정한다. 일반 사용자 계정에서 이 설치 시험을 실행하지 않는다.

### 미리보기 12의 첫 키 비교

창 B의 첫 키를 처리할 때 비로소 입력기가 B를 식별하는 경우를 추가했다. 이때 이전 방식의
`selectMode` 응답이 첫 키 처리 뒤에 오도록 구성했다. 기존 자판으로 첫 글자를 처리하면
뒤의 두 키만 새 자판에서 해석된다. 수정본은 창을 복원할 때만 포커스와 현재 소스를 다시
확인하고 활성화된 구름 두 자판 사이에서 TIS 선택을 요청한다. 처리 직전 실제 선택 결과를
따른다. 거부된 경우 다른 요청을 큐에 넣거나 키를 재전송하지 않는다.

같은 모의 클라이언트를 사용해 `f7b5202`의 코어와 수정 코어를 비교한 결과다.
`first-bind-en`과 `first-bind-ko`는 TIS 직접 요청이 즉시 반영되는 상황을 가정한다.
실제 macOS의 응답 지연은 [독립 시험 앱](../live-check/README.md)에서 따로 확인한다.

| 시나리오 | 미리보기 11 | 미리보기 12 |
| --- | ---: | ---: |
| 처음 방문한 창에서 영문으로 복원 | 0/30 | 30/30 |
| 처음 방문한 창에서 한글로 복원 | 0/30 | 30/30 |
| 자판 전환 거부 시 원래 자판 유지 | 30/30 | 30/30 |
| 전체 50개 시나리오 | 1,440/1,500 | 1,500/1,500 |

### 창 B의 입력 전 자판과 첫 키를 나눠 검사하기

`--selection`의 첫 `focus` 표본은 창 A에 해당한다. 창 B로 이동하는 아래 시험은
`focus-b`, `before-g`, `first-g`와 공백 확정 후 출력까지 구분한다.
각 행은 한글과 영문을 목표로 각각 30회씩 시험한 미리보기 12의 결과다.

| 모의 조건 | B 포커스 때 목표 자판 | 첫 키 직전 목표 자판 | 공백 확정 때 목표 자판 | 첫 글자와 확정 결과가 당시 TIS와 일치 |
| --- | ---: | ---: | ---: | ---: |
| 포커스 때 IMK 활성화 (`focus-bind-*`) | 60/60 | 60/60 | 60/60 | 60/60 |
| 첫 키에서 창 식별 (`first-bind-en`, `first-bind-ko`) | 0/60 | 0/60 | 60/60 | 60/60 |
| 활성화 후 반대 자판으로 변경 (`focus-override-*`) | 60/60 | 0/60 | 0/60 | 60/60 |

마지막 조건에서는 포커스 복원이 성공한 뒤 TIS만 바꾼다. 이때 첫 키가 더 최근의 선택을
따르는지 검사한다. 창 규칙대로 복원된 것으로 세지 않는다. 실제 문서별 자동 복원과
수동 전환 중 어느 쪽이 개입했는지는 이 조건으로 구별할 수 없다.

네 시나리오를 추가한 같은 시험기로 재빌드한 결과, 54개 시나리오의 기대 동작 검사에서
미리보기 11(`f7b5202`)은 1,440/1,620건, 미리보기 12(`c94c7c4`)는 1,620/1,620건이
통과했다. 이전 코어는 위 조건에서 창 B의 즉시 선택 요청을 확인하지 못했다.
미리보기 12의 모의 창 복원은 400/400건, 일반 전환은 1,000/1,000건, 편집 검사는
16/16건 통과했다. 모의 결과만으로 실제 메뉴 아이콘의 갱신 시점을 판정하지 않는다.

### 창을 떠날 때 뒤늦게 연결된 입력기

`stage-unbound-return`은 A를 한글로 설정하고 B의 영문 자판을 먼저 선택한다. B에
대한 첫 IMK 활성화가 지연되어, B를 떠나는 순간에는 이미 A의 한글 자판이 선택된
조건을 재현한다. 다시 B로 돌아올 때 영문이 선택되어야 하며 첫 글자와 확정 결과는
각각 `g`, `gks `여야 한다. 이 순서는 원인을 분리하기 위한 모의 조건이다.

| 동일한 시험기 | 미리보기 12 | 미리보기 15 | 미리보기 16 |
| --- | ---: | ---: | ---: |
| 지연 활성화 후 B 재방문 | 0/30 | 0/30 | 30/30 |
| 전체 87개 시나리오 | 2,130/2,610 | 2,580/2,610 | 2,610/2,610 |

12에는 입력 전 선택 기능이 없다. 기능 호출 여부를 확인하는 검사도 포함되므로
위 차이를 오타 수나 사용자 환경의 발생률로 해석할 수 없다. 구름 16은 다음 창에서
사용할 언어와 해당 창에 실제 연결된 조합기를 구분한다. 창을 떠날 때 들어온
자판 통지는 전면 창, 현재 자판, 요청 세대가 그대로인지 다시 확인한 후 반영한다.

### 새 창의 첫 Shift+Space와 뒤늦은 자판 통지

위에서 준비한 `work`와 `FRAMEWORKS`로 두 코어에 같은 시험기를 연결한다.
설치하거나 실제 문서에 입력하지 않는다. 미리보기 16은 아래 열한 조건에서 실패해
종료 코드 1을 반환한다. 다른 종료 코드는 빌드 또는 실행 오류로 확인한다.

```sh
mkdir -p "$work/preview16"
git archive 63fc668 OSXCore | tar -x -C "$work/preview16"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" entry16 "$work/preview16/OSXCore"
GUREUM_TEST_SELECTION=1 bash tools/compare/build.sh "$work" candidate "$PWD/OSXCore"
"$work/entry16" --selection > "$work/entry16.tsv" || test "$?" = 1
"$work/candidate" --selection > "$work/candidate.tsv"
grep -E '^(sync|coverage|unverified) entry-' "$work/"{entry16,candidate}.tsv
```

모의 창을 반대 자판으로 시작하고 활성화 직후의 자판과 조합기를 확인한다.
준비용 문자를 치지 않는다. `entry-late-*`는 선택된 자판을 유지한 채 직전 자판의
`setValue`를 다시 전달한다. `entry-delayed-*`에서는 요청을 받은 클라이언트가
나중에 자판 변경을 확인한다. 이 중 `entry-delayed-notice-*`는 `setValue` 없이
TIS 통지만 받은 직후에 조합기의 모드와 실제 대리 객체가 선택된 자판에 맞는지 검사한다.
Shift+Space를 한 번만 처리했는지, 예상 밖의 공백이
들어갔는지, 첫 글자와 공백 처리 직후의 조합과 확정 결과가 맞는지 함께 검사한다.

| 모의 조건 | 미리보기 16 | 미리보기 20 |
| --- | ---: | ---: |
| 이전 자판 통지 뒤 첫 입력 또는 첫 Shift+Space, 양방향 4종 | 0/120 | 120/120 |
| 활성화 요청 후 TIS 통지만 수신, 양방향 2종 | 0/60 | 60/60 |
| Shift+Space 직후 다른 창을 거쳐 복귀하고 이전 자판 통지 수신 | 0/30 | 30/30 |
| 새 창 전환·선택 응답 지연·사전 선택·조합 중 전환·반복 키·Shift 보호 8종 | 240/240 | 240/240 |
| 새 창에서 활성화보다 먼저 도착한 전환키, 보조 키 통지 유무와 양방향 4종 | 0/120 | 120/120 |
| 기존 87종을 포함한 전체 106종 | 2,850/3,180 | 3,180/3,180 |

추가한 570건에서 두 버전 모두 최종 출력은 맞았다. 미리보기 16에서는 210건에서
처리 직전 자판과 조합기가 달랐다. 나머지 120건에서는 전환 후 목표 자판이 이미
선택되어 있는데도 반대 방향으로 바꿨다가 되돌리는 요청이 발생했다.
`entry-unbound-*`는 A에서 B로 이동하면서 활성화 콜백을 생략한다.
첫 Shift+Space와 반복 키를 처리할 때 중간 자판 선택 요청이 없고, 공백이 남지 않으며
이후의 첫 글자와 확정 결과가 일치해야 한다. `coverage`의 `keydown`은 시험기가
예상한 횟수만큼 입력기의 `handle`을 호출한 표본 수다. 이 시험은 `WindowModes.prepare`에
직접 활성화를 전달하므로 실제 macOS가 새 창의 IMK 연결과 키 전달을 마쳤는지
판정할 수 없다.

별도의 대조군에서는 키를 처리기에 전달하지 않고 시험 입력란이 직접 삽입하게 한다.
양쪽 버전에서 영문만 입력한 30건은 `gks `가 나왔고, Shift+Space로 시작한
30건에는 선행 공백이 들어갔다. 60건 모두 `unverified`로 분리하고 통과 합계에서
제외한다. 실제 키 전달은 [두 창 시험 앱](../live-check/README.md)에서 별도로 확인한다.
