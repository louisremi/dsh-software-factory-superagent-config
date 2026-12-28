#!/usr/bin/env bash
# One-time: in the profile of dsh-lr or superagent-sf, replaces the plugins that
# moved from the @louisremi npm scope to @dsh-software-factory. Installing the
# new ones next to the old would load them twice. Run in the VM, from
# ~/dsh-stack, once the release that bundles the new names is deployed:
#
#   ./scripts/rename-plugins.sh superagent-sf
#
# It stops the service, keeps package.json and pnpm-lock.yaml as
# *.before-rename, and starts the service again whatever happens. On any
# failure, including a plugin dsh would leave out, the old profile is restored.
set -euo pipefail
cd "$(dirname "$0")/.."
service="${1:-}"
case "${service}" in
  dsh-lr | superagent-sf) ;;
  *) echo "usage: $0 dsh-lr|superagent-sf" >&2; exit 2 ;;
esac

# `start`, not `up`: only deploy-remote.sh knows the config hashes `up` needs.
trap 'docker compose start --wait "${service}"' EXIT
docker compose stop "${service}"
docker compose run --rm --no-deps -T --entrypoint sh "${service}" -s <<'SH'
set -eu
cd "${DSH_HOME:?}/profiles/web"
plugin() { dsh plugin --profile web "$@"; }
has() { node -e 'process.exit(process.argv[1] in (require("./package.json").dependencies ?? {}) ? 0 : 1)' "$1"; }

old="" new=""
for spec in dsh-github-login@0.2.0 dsh-oidc-login@0.4.0 dsh-shodh-memory@0.4.0; do
  name="${spec%@*}"
  if has "@louisremi/${name}"; then
    old="${old} @louisremi/${name}"; new="${new} @dsh-software-factory/${spec}"
  fi
done
[ -n "${old}" ] || { echo "nothing to rename"; exit 0; }

cp -p package.json package.json.before-rename
cp -p pnpm-lock.yaml pnpm-lock.yaml.before-rename
restore() {
  echo "failed: restoring the old profile" >&2
  cp -p package.json.before-rename package.json
  cp -p pnpm-lock.yaml.before-rename pnpm-lock.yaml
  plugin install --frozen-lockfile
  exit 1
}
# shellcheck disable=SC2086  # lists of package names
{ plugin remove ${old} && plugin add ${new}; } || restore
dump="$(dsh web --dump-config 2>&1)" || { printf '%s\n' "${dump}" | tail -5 >&2; restore; }
if printf '%s\n' "${dump}" | grep 'skipping profile bundle'; then restore; fi
echo "renamed:${new}"
SH
