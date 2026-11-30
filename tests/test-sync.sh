#!/usr/bin/env bash
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
sync_sh="$repo_root/launch/steps/sync.sh"
pi_ver="9.9.9"

mkdir -p "$HOME/tmp"
fixture_root="$(mktemp -d "$HOME/tmp/pi-sync-test.XXXXXX")"
trap 'rm -rf "$fixture_root"' EXIT

fixture_home="$fixture_root/home"
fixture_cache="$fixture_home/tmp/pi-cache"
pi_release="$fixture_home/.pi/agent/install/releases/$pi_ver/node_modules/@earendil-works/pi-coding-agent"
sync_out="$fixture_root/sync.out"
sync_err="$fixture_root/sync.err"

build_fixture() {
  rm -rf "$fixture_home"
  mkdir -p "$fixture_home/pi-sandbox/bin" "$fixture_home/pi-sandbox/skills" \
    "$pi_release/dist/bundle" "$fixture_home/.config/nvim" "$fixture_home/dotfiles" \
    "$fixture_home/credentials/git" "$fixture_home/credentials/agents-credentials" "$fixture_home/tmp"
  printf '%s\n' "$pi_ver" >"$fixture_home/.pi/agent/install/current-version"
  : >"$pi_release/dist/bundle/cli.js"
  cp -a "$repo_root/launch" "$fixture_home/pi-sandbox/launch"
  cp -a "$repo_root/platform" "$fixture_home/pi-sandbox/platform"
  cp -a "$repo_root/bin/pi" "$fixture_home/pi-sandbox/bin/pi"
  cp -a "$repo_root/skills/sandbox-environment" "$fixture_home/pi-sandbox/skills/sandbox-environment"
  cat >"$fixture_home/dotfiles/gitconfig" <<'EOF'
[include]
	path = ~/.config/git/credentials.gitconfig
EOF
  printf '[user]\n\tname = sandbox\n' >"$fixture_home/credentials/git/gitconfig"
  printf 'https://u:fake-token@gitlab.pinkzone.dev\nhttps://u:fake-token@github.com\n' \
    >"$fixture_home/credentials/agents-credentials/git-credentials"
}

run_sync() {
  env HOME="$fixture_home" PI_SANDBOX_PLATFORM=macos "$sync_sh" >"$sync_out" 2>"$sync_err"
}

file_mode() { stat -f '%Lp' "$1" 2>/dev/null || stat -c '%a' "$1"; }

case_index=0
failures=0
begin_case() { case_name="$1"; case_problems=""; (( ++case_index )); }
check_case() {
  local desc="$1"
  shift
  if ! "$@" >/dev/null 2>&1; then
    case_problems="$case_problems | $desc"
  fi
}
end_case() {
  if [ -z "$case_problems" ]; then
    echo "ok $case_index $case_name"
  else
    echo "FAIL $case_index $case_name:$case_problems"
    (( ++failures ))
  fi
}

begin_case "ok"
build_fixture
mkdir -p "$fixture_cache"
: >"$fixture_cache/gitconfig"
: >"$fixture_cache/git-credentials"
run_sync
rc=$?
check_case "rc=0" test "$rc" -eq 0
check_case "agent-creds/gitconfig существует" test -f "$fixture_cache/agent-creds/gitconfig"
check_case "agent-creds/git-credentials существует" test -f "$fixture_cache/agent-creds/git-credentials"
check_case "права agent-creds/gitconfig 600" test "$(file_mode "$fixture_cache/agent-creds/gitconfig")" = 600
check_case "права agent-creds/git-credentials 600" test "$(file_mode "$fixture_cache/agent-creds/git-credentials")" = 600
check_case "gitconfig содержит [safe]" grep -Fq '[safe]' "$fixture_cache/agent-creds/gitconfig"
check_case "gitconfig содержит credentials-git-include" \
  grep -Fq 'path = ~/credentials/git/gitconfig' "$fixture_cache/agent-creds/gitconfig"
check_case "в корне кэша нет gitconfig" test ! -e "$fixture_cache/gitconfig"
check_case "в корне кэша нет git-credentials" test ! -e "$fixture_cache/git-credentials"
end_case

begin_case "нет agents-credentials/git-credentials"
rm -f "$fixture_home/credentials/agents-credentials/git-credentials"
run_sync
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "stderr: нет источника" grep -Fq 'agents-credentials/git-credentials' "$sync_err"
check_case "sync-lock снят" test ! -d "$fixture_cache/.sync-lock"
end_case

begin_case "agents-credentials/git-credentials пустой"
build_fixture
: >"$fixture_home/credentials/agents-credentials/git-credentials"
run_sync
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "stderr: пуст источник" grep -Fq 'пуст' "$sync_err"
check_case "sync-lock снят" test ! -d "$fixture_cache/.sync-lock"
end_case

begin_case "инвариант compose"
build_fixture
run_sync
rc=$?
check_case "rc=0" test "$rc" -eq 0
sync_created_dirs=(brain nvim dotfiles credentials agent-creds)
preflight_created_dirs=(herdr-bridge)
compose_pi_cache_binds_expected="$(printf '%s\n' "${sync_created_dirs[@]}" "${preflight_created_dirs[@]}" | sort)"
for preflight_dir in "${preflight_created_dirs[@]}"; do
  mkdir -p "$fixture_cache/$preflight_dir"
done
compose_pi_cache_binds_collected="$(cat "$repo_root/compose.yaml" "$repo_root"/platform/*/compose.override.yaml \
  | sed -n 's#^.*[$]{AGENT_HOME}/tmp/pi-cache/\([^:]*\):.*#\1#p' | sort -u)"
check_case "набор pi-cache bind-источников" test "$compose_pi_cache_binds_collected" = "$compose_pi_cache_binds_expected"
while IFS= read -r cache_dir; do
  [ -n "$cache_dir" ] || continue
  check_case "$cache_dir - каталог" test -d "$fixture_cache/$cache_dir"
done <<<"$compose_pi_cache_binds_collected"
end_case

echo "итог: $((case_index - failures))/$case_index кейсов ok, $failures FAIL"
(( failures == 0 )) || exit 1
