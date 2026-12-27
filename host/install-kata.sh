#!/usr/bin/env bash
# One-time host setup (run manually on the VPS, not by CI): installs Kata
# Containers (runtime-rs, QEMU) and registers the `kata` runtime in Docker,
# keeping the other runtimes (sysbox-runc). Restarts dockerd: every container
# restarts (restart: unless-stopped brings them back).
# Follows docs/kata-docker.md of DshSoftwareFactory/dsh-software-factory.
#
#   sudo ./host/install-kata.sh
set -euo pipefail

KATA_VER=4.4.0
KATA_SHA256_AMD64=ccbc0cbc591089d0c57012b78da64b23ef43e0bac0f869dc7bfebe8588c33986
KATA_SHA256_ARM64=9dd4407d4b756858fe9ce33322a605f5a932743839a8ec47108e8513dcc3aaa3

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
[ -e /dev/kvm ] || { echo "/dev/kvm is missing: enable (nested) virtualization" >&2; exit 1; }
for c in curl jq zstd sha256sum; do command -v "$c" >/dev/null || { echo "missing: $c" >&2; exit 1; }; done

case "$(uname -m)" in
  x86_64) arch=amd64; sha=$KATA_SHA256_AMD64 ;;
  aarch64) arch=arm64; sha=$KATA_SHA256_ARM64 ;;
  *) echo "unsupported architecture" >&2; exit 1 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tarball="kata-static-${KATA_VER}-${arch}.tar.zst"

if [ ! -x /opt/kata/runtime-rs/bin/containerd-shim-kata-v2 ]; then
  curl -fsSL -o "$work/$tarball" \
    "https://github.com/kata-containers/kata-containers/releases/download/${KATA_VER}/${tarball}"
  # Chained: nothing is unpacked unless the digest matches.
  echo "${sha}  $work/$tarball" | sha256sum --check --strict - \
    && tar --zstd -xf "$work/$tarball" -C /
fi

mkdir -p /etc/docker
kata='{
  "runtimeType": "/opt/kata/runtime-rs/bin/containerd-shim-kata-v2",
  "options": {
    "ConfigPath": "/opt/kata/share/defaults/kata-containers/runtime-rs/configuration-qemu-runtime-rs.toml"
  }
}'
if [ -s /etc/docker/daemon.json ]; then
  cp -a /etc/docker/daemon.json "/etc/docker/daemon.json.bak-$(date +%Y%m%d%H%M%S)"
  jq --argjson kata "$kata" '.runtimes.kata = $kata' /etc/docker/daemon.json > "$work/daemon.json"
else
  jq -n --argjson kata "$kata" '{runtimes: {kata: $kata}}' > "$work/daemon.json"
fi
install -m 0644 "$work/daemon.json" /etc/docker/daemon.json

systemctl restart docker

host_kernel="$(uname -r)"
guest_kernel="$(docker run --rm --runtime=kata alpine:3 uname -r)"
echo "host kernel:  ${host_kernel}"
echo "guest kernel: ${guest_kernel}"
[ "${host_kernel}" != "${guest_kernel}" ] || { echo "kata guest kernel equals the host kernel: not running in a VM" >&2; exit 1; }
echo "kata runtime OK"
