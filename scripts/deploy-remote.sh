#!/usr/bin/env bash
# Runs in the VM, over SSH from deploy.yml. Reads secrets as NAME=BASE64 lines
# on stdin (never on the command line), writes them as mode-600 files, then
# brings the stack up and waits for health. Only services whose definition,
# mounted files or secrets changed are recreated.
set -euo pipefail
cd "$(dirname "$0")/.."

umask 077
mkdir -p secrets tsdproxy/config

# NAME -> file -> services that mount it
declare -A FILE=(
  [DSH_LR_GITHUB_CLIENT_SECRET]=secrets/dsh_lr_github_client_secret
  [SUPERAGENT_SF_GITHUB_CLIENT_SECRET]=secrets/superagent_sf_github_client_secret
  [SUPERAGENT_SF_GH_TOKEN]=secrets/superagent_sf_gh_token
  [DEEPSEEK_API_KEY]=secrets/deepseek_api_key
  [R9700_API_KEY]=secrets/r9700_api_key
  [LLAMA_API_KEY]=secrets/llama_api_key
  [SHODH_API_KEY]=secrets/shodh_api_key
  [RESTIC_PASSWORD]=secrets/restic_password
  [RESTIC_REST_PASSWORD]=secrets/restic_rest_password
  [BACKUP_HEALTHCHECK_URL]=secrets/backup_healthcheck_url
  [TSDPROXY_AUTHKEY]=tsdproxy/config/authkey
)
declare -A SERVICES=(
  [DSH_LR_GITHUB_CLIENT_SECRET]="dsh-lr"
  [SUPERAGENT_SF_GITHUB_CLIENT_SECRET]="superagent-sf"
  [SUPERAGENT_SF_GH_TOKEN]="superagent-sf"
  [DEEPSEEK_API_KEY]="dsh-lr superagent-sf"
  [R9700_API_KEY]="dsh-lr"
  [LLAMA_API_KEY]="dsh-lr"
  [SHODH_API_KEY]="dsh-lr"
  [RESTIC_PASSWORD]="backup"
  [RESTIC_REST_PASSWORD]="backup"
  [BACKUP_HEALTHCHECK_URL]="backup"
  [TSDPROXY_AUTHKEY]="tsdproxy"
)

if [ "${1:-}" = --secret-names ]; then printf '%s\n' "${!FILE[@]}" | sort; exit 0; fi

declare -A recreate=() seen=()
while IFS='=' read -r name b64; do
  [ -n "${name}" ] || continue
  [ -n "${FILE[$name]:-}" ] || { echo "unknown secret: ${name}" >&2; exit 1; }
  [ -n "${b64}" ] || { echo "empty secret: ${name}" >&2; exit 1; }
  seen[$name]=1
  f="${FILE[$name]}"
  tmp="$(mktemp "${f}.XXXXXX")"
  printf '%s' "${b64}" | base64 -d > "${tmp}"
  if [ -f "${f}" ] && cmp -s "${tmp}" "${f}"; then
    rm -f "${tmp}"
  else
    mv -f "${tmp}" "${f}"
    for service in ${SERVICES[$name]}; do recreate[$service]=1; done
    echo "secret updated: ${name}"
  fi
done
for name in "${!FILE[@]}"; do
  [ -n "${seen[$name]:-}" ] || { echo "missing secret: ${name}" >&2; exit 1; }
done
# shodh reads its key from the environment only; Compose notices this change.
printf 'SHODH_API_KEYS=%s\n' "$(cat secrets/shodh_api_key)" > secrets/shodh.env

hash_of() { find "$@" -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16; }
export TSDPROXY_CONFIG_HASH DSH_LR_CONFIG_HASH SUPERAGENT_SF_CONFIG_HASH DIND_CONFIG_HASH BACKUP_CONFIG_HASH
TSDPROXY_CONFIG_HASH="$(hash_of tsdproxy/config/tsdproxy.yaml)"
DSH_LR_CONFIG_HASH="$(hash_of config dsh-lr)"
SUPERAGENT_SF_CONFIG_HASH="$(hash_of config superagent-sf)"
DIND_CONFIG_HASH="$(hash_of dind)"
BACKUP_CONFIG_HASH="$(hash_of backup)"

docker compose config -q
docker compose pull --quiet
if [ "${#recreate[@]}" -gt 0 ]; then
  echo "recreating for a changed secret: ${!recreate[*]}"
  docker compose rm --stop --force "${!recreate[@]}"
fi
docker compose up -d --remove-orphans --wait --wait-timeout 300
docker compose ps
docker image prune -f >/dev/null
