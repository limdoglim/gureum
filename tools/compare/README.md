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
