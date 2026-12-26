#!/bin/sh
# One-time, during the migration: moves the old `web` profile to plugin
# versions that accept dsh 0.4 and to GitHub sign-in. Runs in a dsh-lr
# container with DSH_HOME=/dsh; idempotent.
set -eu
profile=/dsh/profiles/web
[ -e "${profile}/package.json.before-0.4" ] || {
  cp -p "${profile}/package.json" "${profile}/package.json.before-0.4"
  cp -p "${profile}/pnpm-lock.yaml" "${profile}/pnpm-lock.yaml.before-0.4"
}
plugin() { dsh plugin --profile web "$@"; }
if grep -q '"@louisremi/dsh-oidc-login"' "${profile}/package.json"; then plugin remove @louisremi/dsh-oidc-login; fi
# Until github.com/Momojie-S/dsh-workspace-mcp/pull/5 is merged: its commit.
plugin add \
  @louisremi/dsh-github-login@0.1.1 \
  @xbzbing/dsh-git-panel@1.23.1 \
  dshmarket@1.88.11 \
  github:louisremi/dsh-workspace-mcp#0f4dc0a689ce14d6bed62cd859facff5ae9e5cd0
# Every line here names a bundle dsh leaves out.
if dsh web --dump-config 2>&1 >/dev/null | grep 'skipping profile bundle'; then exit 1; fi
echo "profile ready"
