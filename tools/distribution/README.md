# 구름 미리보기 1.13.3-preview.1

[limdoglim/gureum](https://github.com/limdoglim/gureum/tree/feature/ime-stability)에서 제작한 비공식 시험판입니다. Apple Silicon용으로 macOS 14.0을 최소 빌드 대상으로 설정했습니다. 검증 환경은 macOS 27.3.1입니다. Developer ID 서명과 Apple 공증이 없어 macOS가 실행을 차단할 수 있습니다. 기존 구름을 유지하고 별도 입력 소스로 시험하세요.

## 설치와 복구

1. 압축을 풀고 **GureumPreview.app**만 사용자 홈의 `~/Library/Input Methods/`에 복사합니다. 같은 이름의 이전 시험판이 있다면 보관해 두세요.
2. 로그아웃하고 다시 로그인한 뒤 시스템 설정 → 키보드 → 텍스트 입력 → 편집에서 **두벌식 (구름 미리보기)**과 **쿼티 (구름 미리보기)**를 추가합니다.
3. 미리보기의 두벌식 또는 쿼티를 선택합니다. Shift + Space로 전환합니다. Shift를 누른 채 대문자를 입력하고 이어서 Space를 누르면 공백이 들어갑니다. 전환하려면 Shift를 뗐다가 다시 누르세요. 이 동작은 입력 메뉴에서 끌 수 있습니다.
4. 중단하려면 ABC 등 다른 입력 소스를 선택하고, 실행한 도우미가 있으면 Control-C로 종료합니다. 미리보기 입력 소스를 제거하고 복사한 미리보기 앱만 삭제한 뒤 다시 로그인합니다. 원래의 구름과 미리보기는 설정을 공유하지 않습니다.

세벌식, 전체 설정 창, Caps Lock 전환, 자동 업데이트는 이 미리보기 패키지에 포함하지 않았습니다. 미리보기 입력기 본체는 키보드 감시용 도우미를 자동으로 실행하지 않습니다.

## 선택 도구

- 오른쪽 ⌘를 전환 전용으로 쓸 때만 입력 메뉴의 **전용 F18**을 켜고 압축을 푼 폴더에서 `./build/GureumRightKey --run-preview`를 실행합니다. macOS 손쉬운 사용 권한이 필요한 세션 전체 키보드 이벤트 도구입니다. 미리보기 입력 소스와 F18 설정을 확인한 경우에만 변환하고 일반 문자 내용은 저장하지 않습니다. [작동 범위와 중단 방법](tools/right-key/README.md)을 먼저 확인하세요.
- `./build/GureumLiveCheck --preview --dry-run`은 TextEdit 시험 준비 상태만 확인합니다. [실제 앱 시험 안내](tools/live-check/README.md)를 읽고 별도 환경에서만 실측하세요. 자동 시험은 키를 전송하지 않습니다.
- [검증 기록](docs/ime-stability/README.md)에는 동일 프로세스에서 실행한 시험과 실제 앱에서 더 확인할 항목이 정리되어 있습니다. 이 문서의 상대 링크는 압축을 푼 폴더 기준입니다.

## 소스와 라이선스

앱 내부 `Contents/Resources/Licenses`에 라이선스 6종, 압축 파일의 `sources`에 빌드에 사용한 외부 라이브러리의 소스와 라이선스, `tools`에 빌드 스크립트와 도우미 소스가 있습니다. 구름 아이콘은 Heeyeun Jeong의 원본을 유지했습니다. LGPL 라이브러리는 교체 가능한 동적 프레임워크로 빌드했습니다.

재빌드하려면 [해당 버전의 포크](https://github.com/limdoglim/gureum/tree/feature/ime-stability)에서 소스 전체를 받아 저장소 루트에서 아래 명령을 실행합니다. Apple Silicon Mac, Command Line Tools, Python 3가 필요합니다. 압축에 든 `sources`의 내용을 빈 작업 디렉터리에 복사했으면 `GUREUM_COMPARE_OFFLINE=1`을 사용할 수 있습니다. 온라인으로 빌드하면 지정된 Git 리비전에서 의존성을 읽어 옵니다.

```sh
work=$(mktemp -d /tmp/gureum-deps.XXXXXXXX)
bash tools/distribution/package.sh "$work" "$PWD/build/preview"
```
