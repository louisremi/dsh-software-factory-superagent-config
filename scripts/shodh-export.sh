#!/usr/bin/env bash
# Runs in the VM: makes a fresh shodh backup of every user, keeps the last 7 of
# each, and writes them to stdout as a tar. The Unraid host calls it every
# night over SSH with a key that can run nothing else (README.md, "Backups").
# Plain copies of the live database would be inconsistent.
set -euo pipefail
cd "$(dirname "$0")/.."

container="$(docker compose ps -q shodh-memory)"
[ -n "${container}" ] || { echo "shodh-memory is not running" >&2; exit 1; }
api() {  # api <path> [json body]; the key stays inside the container
  # shellcheck disable=SC2016
  docker exec -i "${container}" sh -c \
    'curl -fsS -m 120 -H "X-API-Key: $SHODH_API_KEYS" -H "Content-Type: application/json" ${2:+-d "$2"} "http://127.0.0.1:3030$1"' \
    sh "$@" </dev/null
}

users="$(api /api/users | jq -r '.[]')"
[ -n "${users}" ] || { echo "shodh returned no users" >&2; exit 1; }
while IFS= read -r user; do
  api /api/backup/create "$(jq -nc --arg u "${user}" '{user_id: $u}')" | jq -e .success >/dev/null \
    || { echo "backup of ${user} failed" >&2; exit 1; }
  api /api/backup/purge "$(jq -nc --arg u "${user}" '{user_id: $u, keep_count: 7}')" >/dev/null
done <<<"${users}"
docker exec "${container}" tar -C /data -cf - backups
