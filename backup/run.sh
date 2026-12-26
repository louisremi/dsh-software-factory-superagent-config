#!/bin/sh
# Encrypted nightly backup of the personal Harness and its workspace, to the
# append-only restic server on the Unraid host (README.md, "Backups").
#
#   run.sh        waits for 00:45 every night (the service's command)
#   run.sh once   backs up now: docker compose exec backup /backup/run.sh once
set -eu
export RESTIC_PASSWORD_FILE=/run/secrets/restic_password RESTIC_CACHE_DIR=/tmp/restic
RESTIC_REST_PASSWORD="$(cat /run/secrets/restic_rest_password)"; export RESTIC_REST_PASSWORD

ping() {  # ping [/start|/fail]; monitoring is optional and never fails a backup
  [ -s /run/secrets/backup_healthcheck_url ] || return 0
  wget -q -T 10 -O /dev/null "$(cat /run/secrets/backup_healthcheck_url)${1:-}" || echo "healthcheck ping failed"
}

backup() {
  # 10: the repository does not exist yet. Any other failure must not create one.
  restic cat config >/dev/null 2>&1 || { [ $? = 10 ] && restic init; } || return 1
  # A file that disappears or cannot be read makes restic exit 3, after saving
  # the rest: report it as a failure, so that it is looked at.
  restic backup --host dsh-lr --exclude-file /backup/excludes.txt --quiet /workspace /dsh || return 1
  restic snapshots --latest 1 --compact
}

once() {
  ping /start
  if backup; then echo "backup OK $(date)"; ping; else echo "backup FAILED $(date)" >&2; ping /fail; return 1; fi
}

if [ "${1:-}" = once ]; then once; exit; fi
trap 'exit 0' TERM INT
while :; do
  now="$(date +%s)"
  next="$(date -d "$(date +%Y-%m-%d) 00:45:00" +%s)"
  [ "${next}" -gt "${now}" ] || next="$(date -d "$(date -d "@$((now + 86400))" +%Y-%m-%d) 00:45:00" +%s)"
  echo "next backup: $(date -d "@${next}")"
  sleep "$((next - now))" & wait $!
  once || true
done
