# 구름 미리보기 1.13.3-preview.16

이 빌드는 기존 구름과 나란히 시험할 수 있도록 만든 별도 macOS 입력기입니다. 입력 소스에는 **두벌식 (구름 미리보기)**와 **쿼티 (구름 미리보기)**만 표시합니다. 구름 입력 메뉴의 **환경설정…**에서 키와 창 동작 예시를 보며 아래 설정을 바꿀 수 있습니다. [설정 도우미와 복구 방법](../distribution/README.md)도 확인하세요.

| 기능 | 기본 상태 | 동작 |
| --- | --- | --- |
| Jump Desktop | 끔 | 활성 Jump 원격 화면에만 Ctrl+Space를 보냅니다. 구름은 접속하는 Mac의 전송 준비만 확인합니다. [원격 Mac마다 이전 입력 소스 선택과 실제 전환을 확인하세요.](../distribution/README.md#jump-desktop에서-caps-lock-사용) |
| Caps Lock으로 전환 | 끔 | Caps Lock 누름을 직접 감지합니다. 기존 F19 방식과는 별도로 선택합니다. 구름 실행 중 ABC에서 두벌식으로 진입, 구름 안에서는 한영 전환 |
| 길게 눌러 대문자 잠금 | 직접 전환 시 켬 | 로컬 앱에서는 0.5초간 누르면 원래 자판으로 돌아가 잠금 전환. Jump 원격 전환 중에는 짧게 눌렀다 떼면 원격 한영 전환, 0.5초간 누르면 로컬 대문자 잠금 전환 |
| 창별 한영 상태 기억 및 자동 전환 | 켬 | 새 창 영문, 기존 창 복원. 현재 앱별로 새 창 한글, 진입 시 영문 또는 한글, 자동 전환 끄기 선택 가능 |
| Shift + Space로 한영 전환 | 켬 | 현재 조합을 확정하고 두벌식과 쿼티를 전환 |
| Shift를 누른 채 입력한 뒤에는 공백 유지 | 켬 | Shift를 계속 누른 채 대문자·쌍자음 등을 친 뒤 Space를 누르면 공백 입력. 전환하려면 Shift를 뗐다가 다시 누름 |
| 전용 F18 (오른쪽 ⌘ 도우미) | 끔 | F18로 한영 전환. 오른쪽 ⌘에 연결하려면 [도우미](../right-key/README.md)를 별도로 `--run-preview`로 실행 |
| Esc로 로마자 전환 | 끔 | 한글 상태에서 Esc 또는 Control + [로 쿼티 전환 |

앱은 오른쪽 ⌘ 도우미를 자동으로 실행하거나 macOS 단축키를 바꾸지 않습니다. 자동 업데이트와 Firebase를 포함하지 않습니다. 설정은 `org.youknowone.Gureum.preview`에 별도로 보관합니다. 번들 ID는 `org.youknowone.inputmethod.Gureum.preview`이며 입력 소스에는 각각 `.han2`, `.qwerty`가 붙습니다.

## 첫 글자를 누르기 전의 자판

구름 쿼티와 두벌식을 쓰는 동안 macOS가 첫 키까지 입력기 연결을 미루는 경우가 있습니다.
미리보기 16은 같은 앱의 창을 오갈 때와 이미 기억한 창으로 돌아올 때 전면 창 번호를 두 번
확인하고 해당 창의 자판을 미리 요청합니다. 입력 소스 알림을 22ms 동안 모은 뒤 35ms 후
다시 확인합니다. 알림이 없는 경우에는 마우스 버튼을 떼거나 보조 키 상태가 변한 직후에도
창을 확인합니다. 이 간격은 실제 메뉴가 바뀌는 시간을 보장하지 않습니다.

입력기와 macOS가 서로의 응답을 기다리지 않도록, 입력기 안에 서명해 포함한
`Contents/Helpers/GureumFocus`가 한 번 요청하고 종료합니다. 별도 창이나 추가 권한이
필요하지 않습니다. 이 도구는 요청 후 180ms가 지나거나, 전면 앱이나 창·자판이 바뀌거나,
키 누름·보조 키 변경·마우스 왼쪽 누름의 누적 횟수가 달라지면 요청을 취소합니다.
키 값과 창 제목, 문서 내용은 사용하지 않습니다. ABC 등 다른 입력기, 보안 입력, Jump 원격
화면과 자동 전환을 끈 앱은 미리 선택하지 않습니다. 조합 중이거나 Caps Lock을 누르는 중,
직접 전환의 응답을 기다리는 중에도 새 요청을 시작하지 않습니다.

미리 선택한 창의 언어와 실제 연결된 조합기를 따로 관리합니다. macOS가 창 진입 직후
이전 자판을 다시 적용하면 한 번만 복원을 재시도합니다. 첫 키가 먼저 전달되면 그때도
현재 창과 선택된 자판을 확인합니다. 일부 새 창의 첫 Shift+Space가 공백으로 입력되는
경우가 있어 [실기기 시험 결과](../live-check/README.md#2027-01-01-미리보기-16-재측정)에 기록했습니다.

## 실행 중인 버전 교체

[미리보기 16 통합 앱](../distribution/README.md)은 명시적으로 업데이트를 선택한 경우 구름 미리보기만 다시 시작합니다. 새 버전이 보낸 응답, 실행 파일 경로와 프로세스 ID를 확인합니다. 이미 응답한 새 입력기에는 종료 요청을 보내지 않습니다.

## 빌드

macOS에서 Command Line Tools, Python 3, 사전 빌드한 의존성이 필요합니다. 저장소 루트에서 실행합니다. 입력 디렉터리에는 `tools/compare/deps.sh`로 준비한 `headers`와 `modules` 및 라이선스 파일이 필요합니다. 아래 예시에서 `Frameworks`는 한자·이모지 및 자판 자료를 포함한 `Hangul.framework`의 상위 폴더입니다.

```sh
export MACOSX_DEPLOYMENT_TARGET=14.0
work=/absolute/path/to/work
FRAMEWORKS="$work/Frameworks" bash tools/preview/build.sh "$work" /absolute/path/to/output
```

Swift 모듈과 정적 라이브러리는 앱의 아키텍처와 최소 macOS 버전에 맞게 미리 빌드하세요. `FRAMEWORKS`를 생략하면 로컬 시험을 위해 기존 `/Library/Input Methods/Gureum.app/Contents/Frameworks`를 읽습니다. 기존 앱은 변경하지 않습니다. 같은 이름의 결과물이 있으면 덮어쓰지 않습니다.

스크립트는 임시 복사본의 소스 ID와 설정 이름만 바꿉니다. Fuse와 SwiftUp을 정적 링크하며 `Hangul.framework`는 앱 내부에 포함합니다. 출력물은 로컬 ad hoc 서명으로 검증한 `GureumPreview.app`입니다. 기본 설정에는 Developer ID 서명과 Apple 공증이 포함되지 않아 다운로드한 앱이 macOS에서 차단될 수 있습니다. 서명 검사는 실행 시험과 별개입니다.

## 설치 전 확인

```sh
app=/absolute/path/to/output/GureumPreview.app
codesign --verify --deep --strict --verbose=2 "$app"
otool -L "$app/Contents/MacOS/GureumPreview"
plutil -p "$app/Contents/Info.plist"
```

현재 빌드 방식은 설치, 실행, 입력 소스 등록을 하지 않습니다. 직접 설치해 시험할 경우 기존 구름 입력기를 보존하고 미리보기만 사용자의 `~/Library/Input Methods/`에 복사합니다. 키보드 설정에서 미리보기 입력 소스를 추가합니다. 교체할 때에는 새 설정 도우미를 사용하세요. 종료하려면 다른 입력 소스로 전환하고 미리보기 소스와 미리보기 앱만 제거합니다.
