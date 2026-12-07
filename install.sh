#!/usr/bin/env sh
# rtsp-recorder 설치(Linux x86_64): wheel 로 uv tool 설치, rtsp-recorder 를 PATH 에 등록
# - wheel: 공개 배포 저장소 Release 에서 로그인 없이 HTTPS 로 받음(아래 판 고정).
#   SHA256SUMS 를 먼저 받아 현재 OS 용 wheel 줄이 정확히 하나인지 보고, wheel 을 받은 뒤 sha256 대조(다르면 삭제·실패)
#   - recorder: https://github.com/E4-Python/rtsp-recorder-dist, endpoint: https://github.com/E4-Python/rtsp-endpoint-dist
#   - 기준 주소는 RTSP_RECORDER_DIST_URL·RTSP_ENDPOINT_DIST_URL(…/releases/download 에 해당, 뒤에 /<태그>/<파일> 을 붙임)로 덮어씀(시험·미러용)
# - 이 스크립트를 파일(install.sh)로 실행했고 같은 폴더에 rtsp_recorder·rtsp_endpoint wheel 이 있으면 받지 않고 그것을 씀
#   (오프라인 설치. 폴더에 두 OS wheel 이 섞여 있어도 현재 OS 용을 고름). `curl | bash`·`sh -s`·`bash -c` 실행은 늘 받음
# - rtsp-endpoint 는 PyPI 에 없는(동명 패키지 위험) 패키지라 반드시 로컬 wheel 경로로 설치
# - 다시 실행하면 --reinstall 로 갱신. 돌던 서비스(systemd 사용자 유닛)는 멈췄다가 다시 시작,
#   백그라운드 실행은 정지(다시 시작은 사용자)
# 한 줄 설치(배포 저장소 main 의 이 파일): curl -fsSL https://github.com/E4-Python/rtsp-recorder-dist/raw/main/install.sh | bash
#   판 고정: curl -fsSL https://github.com/E4-Python/rtsp-recorder-dist/releases/download/<태그>/install.sh | bash
# 자동으로 받거나 바꾸는 것(실행 직전 stderr 에 한 줄씩 알림):
# - uv 가 없으면 공식 설치 스크립트(https://astral.sh/uv/install.sh) 실행
# - uv 가 정식 Python 3.15 를 모르면 uv 갱신(uv self update → pip install -U uv 순)
# - uv 관리형 정식 Python 3.15 다운로드(프리릴리스가 있어도 정식판을 받아 씀: wheel 이 정식판 기준)
# 사용: sh install.sh   (종료 코드 0 성공, 1 실패)
# 본문 전체를 main 함수로 감싸 맨 끝에서 호출(받다 끊긴 스크립트가 반쯤 실행되지 않게)
set -eu

# Release 첨부 때 CI(scripts/fill_install_tags.py)가 채움
RECORDER_TAG="v0.8.0"
ENDPOINT_TAG="v0.1.1"
RECORDER_DIST_URL="${RTSP_RECORDER_DIST_URL:-https://github.com/E4-Python/rtsp-recorder-dist/releases/download}"
ENDPOINT_DIST_URL="${RTSP_ENDPOINT_DIST_URL:-https://github.com/E4-Python/rtsp-endpoint-dist/releases/download}"
RECORDER_GLOB='rtsp_recorder-*-cp315-cp315-*manylinux*x86_64*.whl'
ENDPOINT_GLOB='rtsp_endpoint-*-cp315-cp315-*manylinux*x86_64*.whl'

note() { echo "$*" >&2; }
# 설치 전에 멈춘 서비스 목록(실패해도 다시 시작)
stopped_units=""
restart_units() {
  units=$stopped_units
  stopped_units=""
  for u in $units; do
    note "서비스 다시 시작: $u"
    systemctl --user start "$u" || note "서비스 다시 시작 실패: $u (systemctl --user status $u 확인)"
  done
}
tmp_dir=""
cleanup() { [ -z "$tmp_dir" ] || rm -rf "$tmp_dir"; }
fail() { echo "$*" >&2; restart_units; exit 1; }

# 폴더($1)에서 패키지($2)의 Linux wheel 하나(없으면 빈 값, 둘 이상이면 오류)
pick() {
  found=""
  count=0
  for f in "$1"/"$2"-*-cp315-cp315-*manylinux*x86_64*.whl; do
    [ -f "$f" ] || continue
    found=$f
    count=$((count + 1))
  done
  if [ "$count" -gt 1 ]; then
    fail "$2 Linux wheel 선택 실패: $count 개 발견(정확히 1개 필요, 폴더 $1)"
  fi
  printf '%s\n' "$found"
}

# URL($1)을 파일($2)로 받음(curl, 없으면 wget)
fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 20 --max-time 900 -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$2" -T 60 "$1"
  else
    echo "curl·wget 없음: 둘 중 하나를 설치하고 다시 실행" >&2
    return 1
  fi
}

# 파일($1)의 sha256 소문자 16진수
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  else
    echo "sha256sum·shasum 없음" >&2
    return 1
  fi
}

# SHA256SUMS($1, `<해시64>  <파일명>` 줄, 파일명 앞 `*` 허용)에서 패턴($2)에 맞는 줄이 정확히 하나일 때 `<해시> <파일명>` 출력
sums_pick() {
  found=""
  count=0
  cr=$(printf '\r')
  while read -r h n || [ -n "$h" ]; do
    n=${n%"$cr"}
    [ -n "$h" ] || continue
    n=${n#\*}
    case "$n" in */*|"") continue ;; esac
    # shellcheck disable=SC2254
    case "$n" in $2) ;; *) continue ;; esac
    case "$h" in *[!0-9a-fA-F]*) echo "SHA256SUMS 형식 오류: 해시가 16진수 아님($n)" >&2; return 1 ;; esac
    [ "${#h}" -eq 64 ] || { echo "SHA256SUMS 형식 오류: 해시 길이 ${#h}(64 필요, $n)" >&2; return 1; }
    found="$h $n"
    count=$((count + 1))
  done <"$1"
  [ "$count" -eq 1 ] || { echo "SHA256SUMS 에서 $2 에 맞는 줄 $count 개(정확히 1개 필요)" >&2; return 1; }
  printf '%s\n' "$found"
}

# 기준 주소($1)·태그($2)·wheel 패턴($3)·받을 폴더($4): SHA256SUMS → wheel → 대조 뒤 wheel 경로 출력
download_wheel() {
  base="$1/$2"
  mkdir -p "$4"
  fetch "$base/SHA256SUMS" "$4/SHA256SUMS" ||
    fail "SHA256SUMS 받기 실패: $base/SHA256SUMS(네트워크·판 태그 확인)"
  entry=$(sums_pick "$4/SHA256SUMS" "$3") || fail "wheel 선택 실패: $base/SHA256SUMS"
  want=${entry%% *}
  name=${entry#* }
  fetch "$base/$name" "$4/$name" || { rm -f "$4/$name"; fail "wheel 받기 실패: $base/$name"; }
  got=$(sha256_of "$4/$name") || { rm -f "$4/$name"; fail "sha256 계산 실패: $name"; }
  if [ "$got" != "$(printf '%s' "$want" | tr 'A-F' 'a-f')" ]; then
    rm -f "$4/$name"
    fail "sha256 불일치로 받은 파일 삭제: $name(기대 $want, 실제 $got)"
  fi
  note "sha256 확인: $name"
  printf '%s\n' "$4/$name"
}

main() {
  trap cleanup EXIT
  case "$RECORDER_TAG$ENDPOINT_TAG" in
    *__*) fail "판 정보 없음(자리표시 미치환): 배포 저장소의 install.sh 사용(curl -fsSL https://github.com/E4-Python/rtsp-recorder-dist/raw/main/install.sh | bash)" ;;
  esac

  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) ;;
    *) fail "지원하지 않는 플랫폼: $(uname -s)-$(uname -m) (Linux x86_64 만 지원)" ;;
  esac

  # 오프라인 경로는 파일 install.sh 로 실행했을 때만(파이프·sh -s·bash -c 는 $0 이 셸 이름)
  recorder=""
  endpoint=""
  if [ -f "$0" ] && [ "$(basename -- "$0")" = install.sh ]; then
    dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
    recorder=$(pick "$dir" rtsp_recorder) || exit 1
    endpoint=$(pick "$dir" rtsp_endpoint) || exit 1
    if [ -n "$recorder" ] && [ -n "$endpoint" ]; then
      note "폴더 wheel 사용(해시 대조 없음): $(basename "$recorder"), $(basename "$endpoint")"
    fi
  fi
  if [ -z "$recorder" ] || [ -z "$endpoint" ]; then
    tmp_dir=$(mktemp -d)
    note "wheel 다운로드: $RECORDER_DIST_URL/$RECORDER_TAG, $ENDPOINT_DIST_URL/$ENDPOINT_TAG"
    recorder=$(download_wheel "$RECORDER_DIST_URL" "$RECORDER_TAG" "$RECORDER_GLOB" "$tmp_dir/recorder") || exit 1
    endpoint=$(download_wheel "$ENDPOINT_DIST_URL" "$ENDPOINT_TAG" "$ENDPOINT_GLOB" "$tmp_dir/endpoint") || exit 1
  fi
  note "설치 대상: $(basename "$recorder"), $(basename "$endpoint")"

  # 1) uv 없음 → 공식 설치 스크립트, 이번 실행의 PATH 에 설치 폴더 추가
  if ! command -v uv >/dev/null 2>&1; then
    note "uv 없음: 공식 설치 스크립트 실행(curl -LsSf https://astral.sh/uv/install.sh | sh)"
    if command -v curl >/dev/null 2>&1; then
      curl -LsSf https://astral.sh/uv/install.sh | sh || fail "uv 설치 실패: https://docs.astral.sh/uv/getting-started/installation/ 참고"
    elif command -v wget >/dev/null 2>&1; then
      wget -qO- https://astral.sh/uv/install.sh | sh || fail "uv 설치 실패: https://docs.astral.sh/uv/getting-started/installation/ 참고"
    else
      fail "uv 설치 실패: curl·wget 없음. 둘 중 하나를 설치하고 다시 실행"
    fi
    for d in "${UV_INSTALL_DIR:-}" "${XDG_BIN_HOME:-}" "$HOME/.local/bin"; do
      if [ -n "$d" ] && [ -d "$d" ]; then PATH="$d:$PATH"; fi
    done
    export PATH
    command -v uv >/dev/null 2>&1 || fail "uv 설치 뒤에도 uv 를 찾지 못함: 새 셸에서 다시 실행"
  fi
  uv=$(command -v uv)
  note "uv 사용: $uv ($("$uv" --version))"

  # 2) uv 가 아는 정식 3.15 판(프리릴리스 a·b·rc, freethreaded 제외) 중 가장 높은 판, 없으면 빈 값
  stable_315() {
    list=$("$uv" python list 3.15 --only-downloads --all-versions 2>/dev/null) || return 0
    printf '%s\n' "$list" | sed -n 's/^cpython-3\.15\.\([0-9][0-9]*\)-.*/\1/p' | sort -n | tail -n 1 |
      sed -n 's/^\([0-9][0-9]*\)$/3.15.\1/p'
  }

  # uv PyPI 패키지로 설치된 uv 면 그 Python(uv.find_uv_bin() 이 같은 파일), 아니면 빈 값
  pip_python() {
    uv_dir=$(dirname -- "$uv")
    real_uv=$(readlink -f -- "$uv")
    for py in "$uv_dir/python3" "$uv_dir/python" "$(command -v python3 2>/dev/null || true)"; do
      [ -n "$py" ] && [ -x "$py" ] || continue
      found=$("$py" -c 'import uv; print(uv.find_uv_bin())' 2>/dev/null) || continue
      if [ "$(readlink -f -- "$found")" = "$real_uv" ]; then
        printf '%s\n' "$py"
        return 0
      fi
    done
  }

  stable=$(stable_315)
  if [ -z "$stable" ]; then
    note "uv 가 정식 Python 3.15 를 모름(오래된 판): uv 갱신 시도"
    note "uv 갱신: uv self update"
    if ! "$uv" self update; then
      py=$(pip_python)
      case "$uv" in
        */homebrew/*|*/linuxbrew/*) fail "uv 갱신 실패: brew upgrade uv 실행 뒤 다시 실행" ;;
      esac
      if [ -n "$py" ]; then
        note "uv 갱신: $py -m pip install -U uv"
        "$py" -m pip install -U uv || fail "uv 갱신 실패: pip 설치 거부(externally-managed 등). pipx upgrade uv 또는 https://docs.astral.sh/uv/getting-started/installation/ 의 공식 설치 뒤 다시 실행"
      else
        fail "uv 갱신 실패: 설치 방식을 알 수 없음($uv). 설치한 도구(패키지 관리자 등)로 갱신 뒤 다시 실행"
      fi
    fi
    hash -r 2>/dev/null || true
    uv=$(command -v uv)
    stable=$(stable_315)
    [ -n "$stable" ] || fail "uv 갱신 뒤에도 정식 Python 3.15 를 모름($uv, $("$uv" --version)): uv 최신판 필요"
  fi

  # 3) 돌던 서비스 정지(SIGTERM 정상 종료), 백그라운드 실행 정지(이전 판이 지원할 때)
  if command -v systemctl >/dev/null 2>&1; then
    active=$(systemctl --user list-units 'rtsp-recorder-*.service' --state=active --plain --no-legend \
      2>/dev/null | awk '{print $1}') || active=""
    for u in $active; do
      note "서비스 정지(설치 뒤 다시 시작): $u"
      systemctl --user stop "$u" || fail "서비스 정지 실패: $u"
      stopped_units="$stopped_units $u"
    done
  fi
  old_exe="$("$uv" tool dir --bin)/rtsp-recorder"
  state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/rtsp-recorder"
  if [ -x "$old_exe" ] && ls "$state_dir"/background-*.json >/dev/null 2>&1; then
    note "백그라운드 실행 정지(설치 뒤 rtsp-recorder background start 로 다시 시작)"
    "$old_exe" background stop >/dev/null || note "백그라운드 정지 실패: rtsp-recorder background status 확인"
  fi

  # 4) 관리형 정식판 확보 후 그 판으로 설치(프리릴리스·시스템 Python 이 골라지지 않게 판·관리형 지정)
  note "Python $stable 다운로드·설치(uv 관리형, 이미 있으면 건너뜀)"
  "$uv" python install "$stable" || fail "Python $stable 설치 실패"
  "$uv" tool install --reinstall --managed-python --python "$stable" "$recorder" --with "$endpoint" ||
    fail "uv tool install 실패"

  # 5) 설치 확인: 도구 venv 의 Python 이 정식판인지, 컴파일 모듈을 실제로 타는 dry-run 이 되는지
  #    사용자 환경변수(CONFIG_FILE·RTSP_* 등)를 뺀 하위 셸에서 실행
  tool_dir=$("$uv" tool dir)
  bin_dir=$("$uv" tool dir --bin)
  tool_python="$tool_dir/rtsp-recorder/bin/python"
  clean_run() {
    (
      for name in $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'); do
        case "$name" in
          CONFIG_FILE|STREAMS|STREAM_PATHS|RTSP_*|RECORDINGS_DIR|SEGMENT_SECONDS|CONTAINER_EXT|RETENTION_*|HEALTH_FILE|HEALTH_MAX_AGE|LOG_FILE|LOG_LEVEL|DURATION_SECONDS|RECORD_AUDIO|FILENAME_STYLE|FFMPEG_BIN)
            unset "$name" ;;
        esac
      done
      RTSP_BASE_URL=rtsp://192.0.2.1:554
      export RTSP_BASE_URL
      "$@"
    )
  }
  [ -x "$tool_python" ] || fail "설치 확인 실패: 도구 Python 없음($tool_python)"
  level=$(clean_run "$tool_python" -c 'import sys; print(sys.version_info.releaselevel, sys.version.split()[0])') ||
    fail "설치 확인 실패: 도구 Python 실행 실패(종료 코드 $?)"
  case "$level" in
    "final "*) ;;
    *) fail "설치 확인 실패: 도구 Python 이 정식판 아님($level). install.sh 다시 실행" ;;
  esac
  rc=0
  clean_run "$bin_dir/rtsp-recorder" --streams main --dry-run >/dev/null || rc=$?
  [ "$rc" -eq 0 ] || fail "설치 확인 실패: rtsp-recorder --dry-run 종료 코드 $rc(Python $level)"
  note "설치 확인: Python $level, rtsp-recorder --dry-run 성공"
  restart_units

  case ":$PATH:" in
    *":$bin_dir:"*) note "설치 완료: rtsp-recorder --help 로 확인" ;;
    *) note "설치 완료. $bin_dir 가 PATH 에 없음: uv tool update-shell 실행 뒤 새 셸에서 rtsp-recorder 사용" ;;
  esac
}

main "$@"
