#!/bin/sh
# Ограничение парсера: токены без '@' (glpat-*/github_pat_* — ок).
secrets_dir="${PI_SECRETS_DIR:-/run/secrets}"
if [ ! -s "$secrets_dir/pi-agent-creds/git-credentials" ]; then
  echo "entrypoint: $secrets_dir/pi-agent-creds/git-credentials пуст или отсутствует" >&2
  exit 1
fi
if [ ! -s "$secrets_dir/pi-agent-creds/gitconfig" ]; then
  echo "entrypoint: $secrets_dir/pi-agent-creds/gitconfig пуст или отсутствует" >&2
  exit 1
fi
install -m 600 "$secrets_dir/pi-agent-creds/git-credentials" "$HOME/.git-credentials" \
  && [ -s "$HOME/.git-credentials" ] \
  || { echo "entrypoint: git-credentials не установлен или пуст" >&2; exit 1; }
install -m 600 "$secrets_dir/pi-agent-creds/gitconfig" "$HOME/.gitconfig" \
  || { echo "entrypoint: не смог установить gitconfig" >&2; exit 1; }
git config --global --includes --list >/dev/null \
  || { echo "entrypoint: git-конфигурация (global+include) не читается — git config --global --includes --list" >&2; exit 1; }
git config --global --includes --get-regexp '^credential\.' >/dev/null \
  || { echo "entrypoint: в git-конфигурации (global+include) нет credential.*" >&2; exit 1; }
f="$HOME/.git-credentials"
while IFS= read -r line; do
  case "$line" in
    https://*github.com*) t=${line#https://*:}; t=${t%%@*}; host=github.com ;;
    https://*gitlab*)
      t=${line#https://*:}; t=${t%%@*}
      host=${line##*@} ;;
    *) continue ;;
  esac
  [ -n "$t" ] || continue
  host="${host%%/*}"
  case "$host" in
    *%3a*) host="${host%%%3a*}:${host#*%3a}" ;;
    *%3A*) host="${host%%%3A*}:${host#*%3A}" ;;
  esac
  git config --global --includes --get-urlmatch credential.helper "https://$host/" >/dev/null \
    || { echo "entrypoint: нет credential.helper для https://$host в git-конфигурации (global+include)" >&2; exit 1; }
  case "$line" in
    https://*github.com*) GH_TOKEN="$t"; export GH_TOKEN ;;
    https://*gitlab*)
      GITLAB_HOST="$host"
      GITLAB_TOKEN="$t"; export GITLAB_HOST GITLAB_TOKEN ;;
  esac
done < "$f"
# Опциональный срез kube/psql: пустой/отсутствующий файл - тихий пропуск, не ошибка;
# kubectl/psql читают дефолтные пути, env не нужен.
for cred_name in kubeconfig pgpass pg_service.conf; do
  cred_src="$secrets_dir/pi-agent-creds/$cred_name"
  [ -s "$cred_src" ] || continue
  case "$cred_name" in
    kubeconfig) mkdir -p "$HOME/.kube"; cred_dest="$HOME/.kube/config" ;;
    pgpass) cred_dest="$HOME/.pgpass" ;;
    pg_service.conf) cred_dest="$HOME/.pg_service.conf" ;;
  esac
  install -m 600 "$cred_src" "$cred_dest" \
    || { echo "entrypoint: не смог установить $cred_name" >&2; exit 1; }
done
exec pi "$@"
