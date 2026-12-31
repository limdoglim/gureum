# TextEdit 한영 전환 비교 시험

설치된 구름 두벌식과 구름 쿼티 사이를 전환하고 macOS 텍스트 편집기(TextEdit)에 실제로 남은 글자를 검사한다. 앱 설치, 권한 요청, 입력기 설정 변경, 이벤트 감시는 하지 않는다. 실행 인자 없이 시작하면 사전 검사만 한다.

## 빌드와 사전 검사

macOS에서 저장소 루트 기준으로 실행한다. 비교할 두 버전에 동일한 시험 도구 바이너리를 쓴다.

```sh
mkdir -p build
xcrun swiftc -swift-version 5 -O -warnings-as-errors tools/live-check/main.swift tools/live-check/TextEdit.swift -o build/GureumLiveCheck
build/GureumLiveCheck --self-test
python3 tools/live-check/compare.py --self-test
build/GureumLiveCheck --dry-run --switch shift-space
```

두 자체 시험은 입력을 전송하지 않는다. Swift 시험은 인자 해석, 단축키 판별, 결과 분류와 통계를, Python 시험은 예제 데이터로 비교 계산과 불완전한 결과 거절을 확인한다. 실제 입력기 동작은 아래 실측으로만 검증할 수 있다.

사전 검사에서 `ready`가 되려면 다음 조건을 충족해야 한다.

- macOS 로그인 세션에서 실행하는 프로세스에 손쉬운 사용 및 이벤트 전송 권한이 있어야 한다. 격리된 환경에서 TIS 또는 AX 조회에 실패해도 `false`가 나온다. 이 결과만으로 설치 여부를 확정할 수 없다.
- TextEdit에 열려 있는 작업이 있다면 직접 저장하고 앱을 종료한다. 시험 도구는 실행 중인 TextEdit을 재사용하지 않는다.
- 구름 쿼티와 구름 두벌식을 입력 소스에 추가한다. 두벌식을 선택한 뒤 구름 쿼티로 돌아와서 시작한다. TextEdit이 열릴 때도 구름 쿼티가 선택되어 있어야 한다.
- 구름의 자판 전환 단축키를 Shift+Space로 맞춘다. 시스템 단축키 및 다른 전환 도구와 겹치지 않게 한다. F18만 시험할 때는 이 포크의 전용 F18 옵션(`RightToggleKey = -18`) 또는 구름의 F18 전환 단축키를 선택하고 `--switch f18`을 쓴다.

### 구름 Preview 검사

일반 구름이 기본 대상이다. `--preview`를 붙이면 구름 Preview의 두벌식과 쿼티만 검사한다. 사전 검사, 시험 창 최초 확인과 매 전환 전후에 같은 입력 소스 ID를 사용한다. 일반 구름과 함께 설치해도 대상이 일치하지 않으면 중단한다.

| 구분 | 일반 구름 | 구름 Preview |
| --- | --- | --- |
| 설정 도메인 | `org.youknowone.Gureum` | `org.youknowone.Gureum.preview` |
| 두벌식 | `org.youknowone.inputmethod.Gureum.han2` | `org.youknowone.inputmethod.Gureum.preview.han2` |
| 쿼티 | `org.youknowone.inputmethod.Gureum.qwerty` | `org.youknowone.inputmethod.Gureum.preview.qwerty` |

```sh
build/GureumLiveCheck --preview --dry-run
build/GureumLiveCheck --preview --dry-run --switch f18
```

Preview 설정에 전환 단축키를 저장하지 않았을 때만 기본 Shift+Space를 적용한다. 직접 해제했거나 다른 단축키를 저장한 경우 해당 값을 우선한다. `ProtectShiftSpace`가 없으면 Preview에서는 켜짐, 일반 구름에서는 꺼짐으로 표시한다. F18은 따로 선택해야 한다. JSON의 `edition`, `using_preview_shortcut_default`, `protect_shift_space`에서 대상과 설정을 확인할 수 있다. 보호 옵션의 값은 참고 정보다. 이 도구는 Shift로 대문자를 입력한 뒤 Shift를 누른 채 공백을 입력하는 상황을 시험하지 않는다.

## 실측

**별도의 시험 계정이나 다른 작업을 하지 않는 시간에만 실행한다.** `--live`로 실행하면 새 TextEdit 프로세스에 임시 파일이 열린다. 실행 중에는 파일을 열거나 입력하지 않는다. 다른 앱으로 전환하면 포커스 검사에서 중단된다. 중단 후에는 마지막으로 전환한 자판이 남을 수 있다.

처음에는 짧게 확인한다. Preview에서는 실측 명령에도 `--preview`를 추가한다.

```sh
build/GureumLiveCheck --live --switch shift-space --gaps 5 --trials 1
```

매 실행이 끝난 뒤 시험 창을 닫고 TextEdit을 종료한다. 임시 파일은 사용자 임시 폴더의 `gureum-check-<UUID>/Gureum-<UUID>.txt`다. 자동 저장될 수 있다. 도구는 다른 문서의 저장이나 종료를 건드리지 않기 위해 닫기, 삭제, 강제 종료를 수행하지 않는다.

원본 v1.13.2에서 구름 쿼티를 선택하고 첫 명령을 실행한다. 그다음 Preview 두벌식과 Preview 쿼티를 차례대로 선택하고 Preview 사전 검사를 통과한 뒤 두 번째 명령을 실행한다. 개선판을 일반 구름 도메인으로 빌드한 경우 두 번째 명령에서도 `--preview`를 뺀다. 어느 버전이 실행 중인지는 별도로 확인한다. 같은 Mac, macOS, 단축키, 자판 설정과 부하 조건을 유지한다.

```sh
build/GureumLiveCheck --live --switch shift-space --trials 1000 > build/before.json
```

```sh
build/GureumLiveCheck --preview --live --switch shift-space --trials 1000 > build/after.json
python3 tools/live-check/compare.py build/before.json build/after.json
```

- 기본 간격은 0, 5, 10, 20, 50ms다. `--gaps 0,5`처럼 일부만 지정할 수 있다. `--trials` 기본값은 1이며 간격별·방향별 최대 1,000회다. 전체 시험은 버전당 10,000번 전환하므로 수십 분 걸린다.
- 영→한은 전환한 뒤 `rks`와 공백을 눌러 `간 `을 확인한다. 한→영은 `rks`로 간을 조합하는 중에 전환한 뒤 `ab`와 공백을 눌러 `간ab `을 확인한다. 마지막 공백까지 UTF-8 바이트가 일치해야 성공이다.
- 첫 측정 전에 양방향 200ms 예비 시험을 한다. 대상 프로세스에 직접 보낸 키가 입력기를 거치지 않거나 설정이 맞지 않으면 중단한다. 예비 시험은 표본에서 제외한다.
- 측정값은 전환 키를 누르는 이벤트와 첫 글자 키를 누르는 이벤트를 **발송한 시각의 차이**다. 포커스 검사가 포함돼 요청 간격을 초과할 수 있다. 0ms는 추가 대기 없음이다. 발송 시각과 앱의 처리 시각은 다르다. p50, p95와 최댓값의 단위는 µs다.
- 한 회의 마지막 공백 발송 후 약 100ms 뒤에 새로 추가된 범위와 최종 입력 소스를 검사한다. 결과는 `exact`, `wrong_language`, `missing`, `duplicate`, `reordered`, `extra`, `changed`로 분류한다. 오류 유형은 출력 패턴에 따른 추정이다. 측정 구간의 실제 소요 시간 분포가 크게 다르면 단순히 오타 수로 개선을 판정할 수 없다.
- 종료 코드 0은 성공, 1은 완주했지만 문자열 오류 발생, 2는 준비 실패 또는 중단이다. 비교 도구는 각 결과의 일반 구름·Preview 구분을 표시하며 중단된 결과, 표본 수, 간격, OS 또는 단축키가 다른 결과를 거절한다. `error_rate_change_percentage_points`는 개선판에서 원본의 오류율을 뺀 값이다. 음수이면 관찰된 오류율이 줄었다.

## 안전장치와 측정 범위

새로 만든 UUID 파일과 내용 표식, PID, 단일 창, 포커스를 가진 텍스트 영역이 일치할 때만 시작한다. 각 키를 누르고 떼기 직전에 PID와 창, 문서 URL, 입력 영역을 다시 확인하고 해당 PID로만 보낸다. 포커스나 커서 위치가 바뀌거나 최종 자판이 예상과 다르면 중단한다. 포커스 검사와 키 전송은 원자적이지 않으므로 실행 중에 같은 TextEdit 프로세스에 다른 문서를 열지 않는다. 전역 이벤트 전송으로 대체하는 경로는 없다.

클립보드를 사용하지 않는다. JSON에는 입력한 글자, 사용자 키 기록, 문서 경로를 넣지 않는다. TextEdit의 임시 문서에는 시험 문자열이 남는다. 이 시험은 물리적인 오른쪽 ⌘와 도우미의 변환, Caps Lock, 다른 앱 전환, Chrome이나 Electron의 동작까지 검증하지 않는다. F18 모드도 변환 이후의 키부터 검사한다.
