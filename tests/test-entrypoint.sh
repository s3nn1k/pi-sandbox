#!/usr/bin/env bash
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
entrypoint="$repo_root/image/entrypoint.sh"

mkdir -p "$HOME/tmp"
fixture_root="$(mktemp -d "$HOME/tmp/pi-entrypoint-test.XXXXXX")"
trap 'rm -rf "$fixture_root"' EXIT

fixture_home="$fixture_root/home"
secrets_parent="$fixture_root/secrets"
secrets_dir="$secrets_parent/pi-agent-creds"
stub_bin="$fixture_root/bin"
stub_out="$fixture_root/stub.out"
stderr_out="$fixture_root/stderr.out"
mkdir -p "$stub_bin"

cat >"$stub_bin/pi" <<'EOF'
#!/usr/bin/env bash
{
  echo "called=yes"
  echo "GITLAB_TOKEN_set=${GITLAB_TOKEN:+yes}"
  echo "GH_TOKEN_set=${GH_TOKEN:+yes}"
  echo "GITLAB_HOST=${GITLAB_HOST:-}"
} >"$PI_STUB_OUT"
exit 0
EOF
chmod +x "$stub_bin/pi"

file_mode() { stat -f '%Lp' "$1" 2>/dev/null || stat -c '%a' "$1" 2>/dev/null; }

stub_value() { sed -n "s/^$1=//p" "$stub_out"; }

fresh_state() {
  rm -rf "$fixture_home" "$secrets_parent"
  mkdir -p "$fixture_home" "$secrets_dir"
  : >"$stub_out"
}

run_entrypoint() {
  env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_COUNT \
    -u GIT_CONFIG_PARAMETERS HOME="$fixture_home" PI_SECRETS_DIR="$secrets_parent" \
    PI_STUB_OUT="$stub_out" PATH="$stub_bin:$PATH" sh "$entrypoint" >/dev/null 2>"$stderr_out"
}

write_store() {
  printf '%s\n' "$@" >"$secrets_dir/git-credentials"
}

write_gitconfig_full() {
  printf '[include]\n\tpath = ~/credentials/git/gitconfig\n' >"$secrets_dir/gitconfig"
  mkdir -p "$fixture_home/credentials/git"
  cat >"$fixture_home/credentials/git/gitconfig" <<'EOF'
[credential "https://gitlab.pinkzone.dev"]
	helper = store
[credential "https://github.com"]
	helper = store
EOF
}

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
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
write_gitconfig_full
run_entrypoint
rc=$?
check_case "rc=0" test "$rc" -eq 0
check_case "установлен ~/.gitconfig" test -f "$fixture_home/.gitconfig"
check_case "установлен ~/.git-credentials" test -f "$fixture_home/.git-credentials"
check_case "права ~/.gitconfig 600" test "$(file_mode "$fixture_home/.gitconfig")" = 600
check_case "права ~/.git-credentials 600" test "$(file_mode "$fixture_home/.git-credentials")" = 600
check_case "GITLAB_HOST=gitlab.pinkzone.dev" test "$(stub_value GITLAB_HOST)" = "gitlab.pinkzone.dev"
check_case "GITLAB_TOKEN непуст" test "$(stub_value GITLAB_TOKEN_set)" = yes
check_case "GH_TOKEN непуст" test "$(stub_value GH_TOKEN_set)" = yes
check_case "pi вызван" test "$(stub_value called)" = yes
end_case

begin_case "gitconfig отсутствует"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
end_case

begin_case "gitconfig пустой"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
: >"$secrets_dir/gitconfig"
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
end_case

begin_case "gitconfig без credential"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
printf '[core]\n\tautocrlf = input\n' >"$secrets_dir/gitconfig"
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "stderr: нет credential.*" grep -Fq 'credential.*' "$stderr_out"
end_case

begin_case "include без хелперов"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
printf '[include]\n\tpath = ~/credentials/git/gitconfig\n' >"$secrets_dir/gitconfig"
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "stderr: нет credential.*" grep -Fq 'credential.*' "$stderr_out"
end_case

begin_case "хелпер только на другой хост"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
printf '[include]\n\tpath = ~/credentials/git/gitconfig\n' >"$secrets_dir/gitconfig"
mkdir -p "$fixture_home/credentials/git"
printf '[credential "https://github.com"]\n\thelper = store\n' >"$fixture_home/credentials/git/gitconfig"
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "stderr: хост без хелпера" grep -Fq "gitlab.pinkzone.dev" "$stderr_out"
end_case

begin_case "глобальный хелпер"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev' 'https://u:fake-token@github.com'
printf '[credential]\n\thelper = store\n' >"$secrets_dir/gitconfig"
run_entrypoint
rc=$?
check_case "rc=0" test "$rc" -eq 0
check_case "pi вызван" test "$(stub_value called)" = yes
end_case

begin_case "git-credentials отсутствует"
fresh_state
write_gitconfig_full
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
end_case

begin_case "git-credentials пустой"
fresh_state
: >"$secrets_dir/git-credentials"
write_gitconfig_full
run_entrypoint
rc=$?
check_case "rc!=0" test "$rc" -ne 0
check_case "pi не вызван" test -z "$(stub_value called)"
check_case "stderr: пуст" grep -Fq 'пуст' "$stderr_out"
end_case

begin_case "стор без gitlab-строки"
fresh_state
write_store 'https://u:fake-token@github.com'
write_gitconfig_full
run_entrypoint
rc=$?
check_case "rc=0" test "$rc" -eq 0
check_case "GITLAB_TOKEN не экспортирована" test -z "$(stub_value GITLAB_TOKEN_set)"
check_case "GH_TOKEN непуст" test "$(stub_value GH_TOKEN_set)" = yes
end_case

begin_case "стор с портом и путём"
fresh_state
write_store 'https://u:fake-token@gitlab.pinkzone.dev:8443/group/repo.git' \
  'https://u:fake-token@gitlab.pinkzone.dev%3a8443' 'https://u:fake-token@github.com'
printf '[include]\n\tpath = ~/credentials/git/gitconfig\n' >"$secrets_dir/gitconfig"
mkdir -p "$fixture_home/credentials/git"
{
  printf '[credential "https://gitlab.pinkzone.dev:8443"]\n\thelper = store\n'
  printf '[credential "https://github.com"]\n\thelper = store\n'
} >"$fixture_home/credentials/git/gitconfig"
run_entrypoint
rc=$?
check_case "rc=0" test "$rc" -eq 0
check_case "GITLAB_HOST=gitlab.pinkzone.dev:8443" test "$(stub_value GITLAB_HOST)" = "gitlab.pinkzone.dev:8443"
check_case "GITLAB_TOKEN непуст" test "$(stub_value GITLAB_TOKEN_set)" = yes
check_case "GH_TOKEN непуст" test "$(stub_value GH_TOKEN_set)" = yes
end_case

echo "итог: $((case_index - failures))/$case_index кейсов ok, $failures FAIL"
(( failures == 0 )) || exit 1
