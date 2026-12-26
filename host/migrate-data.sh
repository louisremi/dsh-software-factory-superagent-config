#!/usr/bin/env bash
# One-time: copies the personal Harness and shodh from the old Compose project
# on the Unraid host into the VM's volumes. Runs as root on the host.
#
#   VM=192.168.1.29 VM_KEY=/path/to/key ./host/migrate-data.sh rehearse
#   VM=192.168.1.29 VM_KEY=/path/to/key ./host/migrate-data.sh final
#
# rehearse: copies while the old containers run. Good for testing only: a
#           database copied while in use may be inconsistent.
#           Stops the new services if the stack is deployed, and leaves them
#           down: never start dsh-lr online on such a copy, it shares the
#           logins and schedules of the harness still running.
# final:    stops the old containers, copies again (only the differences),
#           checks, moves the profile to dsh 0.4 plugins, and starts the new
#           ones. Needs the stack deployed once. On any failure it stops the
#           new ones and starts the old ones again. The old volumes are only
#           ever read. On success it retires the old services in their Compose
#           file, which Unraid starts again at boot.
#
# Both replace what is in the VM's volumes, so both refuse to run once the old
# containers are stopped or retired: the VM then holds the live data.
set -euo pipefail

mode="${1:-}"
case "${mode}" in rehearse|final) ;; *) echo "usage: $0 rehearse|final" >&2; exit 2 ;; esac
: "${VM:?}" "${VM_KEY:?}"

OLD_CONTAINERS=(deepseek-harness shodh-memory)
# dind-dsh too: its containers can write to the workspace being copied.
NEW_SERVICES=(dsh-lr dind-dsh shodh-memory)
OLD_COMPOSE="${OLD_COMPOSE:-/mnt/user/appdata/compose-manager/local-ai/docker-compose.yml}"
RETIRE=(deepseek-harness-init deepseek-harness shodh-memory-init shodh-memory)
VOLUMES=/var/lib/docker/volumes
TOOLS=/mnt/cache/appdata/deepseek-harness-container/tools
OLD_WORKSPACE=/mnt/cache/workspace

ssh_cmd=(ssh -i "${VM_KEY}" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=${VM_KEY}.known_hosts" -o LogLevel=ERROR)
vm() { "${ssh_cmd[@]}" "ubuntu@${VM}" "$@"; }

copy() {  # copy <source dir> <volume> [subdirectory] [rsync options...]
  local source="$1" label="$2/$3" target="${VOLUMES}/dsh-stack_$2/_data/$3"; shift 3
  vm "sudo install -d -o 1000 -g 1000 '${target}'"
  # 24: files that vanished during the copy, expected while rehearsing.
  rsync -aHS --delete --numeric-ids --chown=1000:1000 --rsync-path="sudo rsync" -e "${ssh_cmd[*]}" "$@" "${source}/" "ubuntu@${VM}:${target}/" \
    || { local rc=$?; [ "${mode}" = rehearse ] && [ "${rc}" = 24 ] || return "${rc}"; }
  echo "copied ${source} -> ${label}"
}

copy_all() {
  local volume
  for volume in dsh-lr-home dsh-lr-workspace shodh-data; do
    vm "docker volume inspect dsh-stack_${volume} >/dev/null 2>&1 || docker volume create --label com.docker.compose.project=dsh-stack --label com.docker.compose.volume=${volume} dsh-stack_${volume} >/dev/null"
  done
  # gh/ and ssh/ come from the old tools folder, below.
  copy "${VOLUMES}/local-ai_dsh-home/_data" dsh-lr-home "" --exclude=/npm-cache --exclude=/gh --exclude=/ssh
  copy "${TOOLS}/.config/gh" dsh-lr-home gh
  copy "${TOOLS}/ssh" dsh-lr-home ssh
  vm "sudo chmod -R go= '${VOLUMES}/dsh-stack_dsh-lr-home/_data/ssh' '${VOLUMES}/dsh-stack_dsh-lr-home/_data/gh'"
  copy "${OLD_WORKSPACE}" dsh-lr-workspace ""
  copy "${VOLUMES}/local-ai_shodh-data/_data" shodh-data ""
}

count() { find "$1" "${@:2}" -type f | wc -l; }
verify() {
  local pair source volume here there
  for pair in "${VOLUMES}/local-ai_dsh-home/_data/sessions:dsh-lr-home/_data/sessions" \
              "${VOLUMES}/local-ai_shodh-data/_data:shodh-data/_data" \
              "${OLD_WORKSPACE}:dsh-lr-workspace/_data"; do
    source="${pair%%:*}" volume="${pair#*:}"
    here="$(count "${source}")"
    there="$(vm "sudo find '${VOLUMES}/dsh-stack_${volume}' -type f | wc -l")"
    echo "${volume}: ${here} files here, ${there} in the VM"
    [ "${here}" = "${there}" ] || { echo "file counts differ" >&2; return 1; }
  done
}

# Before anything is stopped or copied. A failed final starts the old containers
# again, so it can be retried.
for container in "${OLD_CONTAINERS[@]}"; do
  state="$(docker inspect -f '{{.State.Running}} {{.HostConfig.RestartPolicy.Name}}' "${container}")" || state="missing"
  case "${state}" in
    "true no"|"true ") ;;
    "true "*) continue ;;
  esac
  echo "refusing to run: ${container} is not in service here (running, restart policy: ${state}). After the cutover, this would overwrite the live data in the VM." >&2
  exit 1
done

if [ "${mode}" = rehearse ]; then
  vm "cd dsh-stack && if [ -f compose.yaml ]; then docker compose stop ${NEW_SERVICES[*]} 2>/dev/null || true; fi"
  copy_all
  exit 0
fi

# Keeps the old services from starting beside the new ones. Only warns: the new
# ones already serve by then.
retire_old() {
  local backup names
  backup="${OLD_COMPOSE}.bak-retire-harness-$(date +%Y%m%d-%H%M%S)"
  names="$(IFS='|'; echo "${RETIRE[*]}")"
  cp -p "${OLD_COMPOSE}" "${backup}" \
    && awk -v re="^  (${names}):\$" '{ print } $0 ~ re {
         print "    # Retired: runs in the dsh-factory VM (github.com/louisremi/dsh-software-factory-superagent-config)."
         print "    profiles: [\"retired\"]" }' "${backup}" > "${OLD_COMPOSE}" \
    && docker compose -f "${OLD_COMPOSE}" config -q \
    && ! docker compose -f "${OLD_COMPOSE}" config --services | grep -xE "${names}" \
    && docker update --restart=no "${OLD_CONTAINERS[@]}" >/dev/null \
    && return 0
  cp -p "${backup}" "${OLD_COMPOSE}"
  echo "WARNING: could not retire the old services in ${OLD_COMPOSE}; do it by hand before the host reboots" >&2
}

# An EXIT trap, not ERR: `set -e` inside a function skips an ERR trap.
finished=0
restore() {
  [ "${finished}" = 0 ] || return 0
  echo "FAILED: starting the old containers again" >&2
  vm "cd dsh-stack && docker compose stop ${NEW_SERVICES[*]}" || true
  docker start "${OLD_CONTAINERS[@]}"
}
trap restore EXIT
trap 'exit 1' HUP INT TERM

echo "started $(date)"
vm "cd dsh-stack && docker compose stop ${NEW_SERVICES[*]}"
docker stop -t 60 "${OLD_CONTAINERS[@]}"
copy_all
verify
vm "cd dsh-stack && docker compose run --rm --no-deps -T -e NPM_CONFIG_CACHE=/dsh/npm-cache -v \"\$PWD/dsh-lr/upgrade-profile.sh:/upgrade-profile.sh:ro\" --entrypoint sh dsh-lr /upgrade-profile.sh" </dev/null
vm "cd dsh-stack && docker compose start --wait --wait-timeout 300 ${NEW_SERVICES[*]}"
finished=1
retire_old
echo "done $(date): the VM serves dsh-lr and shodh-memory"
