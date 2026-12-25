#!/usr/bin/env bash
# One-time host setup (run manually on the VPS, not by CI): a swapfile so a
# memory spike gets slow instead of waking the kernel's global OOM killer
# (the host has 7.6 GB RAM and no swap, shared with a Kata microVM that keeps
# every page its guest touched). Idempotent.
#
#   sudo ./host/setup-swap.sh        # 2G (default)
#   sudo SWAP_SIZE=4G ./host/setup-swap.sh
set -euo pipefail

SWAP_FILE=/swapfile
SWAP_SIZE="${SWAP_SIZE:-2G}"
SWAPPINESS="${SWAPPINESS:-10}"

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
fstype="$(findmnt -no FSTYPE -T "$(dirname "${SWAP_FILE}")")"
case "${fstype}" in
  ext4|xfs) ;;
  *) echo "refusing: swapfile on ${fstype} needs special handling" >&2; exit 1 ;;
esac

active="$(swapon --show=NAME --noheadings)"
if grep -qx "${SWAP_FILE}" <<<"${active}"; then
  echo "swap already active on ${SWAP_FILE}"
else
  if [ ! -f "${SWAP_FILE}" ]; then
    fallocate -l "${SWAP_SIZE}" "${SWAP_FILE}"
    chmod 600 "${SWAP_FILE}"
    mkswap "${SWAP_FILE}" >/dev/null
  fi
  swapon "${SWAP_FILE}"
fi

grep -qE "^${SWAP_FILE}[[:space:]]" /etc/fstab \
  || echo "${SWAP_FILE} none swap sw 0 0" >> /etc/fstab

# Prefer RAM: swap is a safety net, not working memory.
echo "vm.swappiness = ${SWAPPINESS}" > /etc/sysctl.d/99-swap.conf
sysctl -q -p /etc/sysctl.d/99-swap.conf

swapon --show
free -h | sed -n '1p;3p'
