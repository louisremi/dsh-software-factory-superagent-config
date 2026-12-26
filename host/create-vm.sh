#!/usr/bin/env bash
# One-time: creates the `dsh-factory` VM. Runs as root on the Unraid host
# (libvirt + Docker), never from CI. Refuses to touch an existing VM or disk.
#
#   SSH_PUBKEY="ssh-ed25519 AAAA... me" ./host/create-vm.sh
#
# The VM gets a DHCP address on br0. Next steps: README.md, "One-time setup".
set -euo pipefail

VM_NAME="${VM_NAME:-dsh-factory}"
VM_DIR="${VM_DIR:-/mnt/cache/domains/${VM_NAME}}"
VM_VCPUS="${VM_VCPUS:-8}"
VM_MEMORY_GIB="${VM_MEMORY_GIB:-16}"
VM_DISK="${VM_DISK:-200G}"
VM_BRIDGE="${VM_BRIDGE:-br0}"
VM_TIMEZONE="${VM_TIMEZONE:-Europe/Paris}"
: "${SSH_PUBKEY:?set SSH_PUBKEY to the public key allowed to log in as ubuntu}"

IMAGE_URL=https://cloud-images.ubuntu.com/releases/resolute/release-20261212/ubuntu-26.04-server-cloudimg-amd64.img
IMAGE_SHA256=3deac6366b7ab3a2f0c60e96292362ec707ea245c8a5d3cbdff02f5afaa6f1c0
# Only used to build the cloud-init ISO: Unraid has no ISO tool.
ISO_IMAGE=alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc

[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
[ -e /dev/kvm ] || { echo "/dev/kvm is missing" >&2; exit 1; }
nested="$(cat /sys/module/kvm_amd/parameters/nested /sys/module/kvm_intel/parameters/nested 2>/dev/null || true)"
case "${nested}" in
  1|Y) ;;
  *) echo "nested virtualization is off: Kata needs it inside the VM" >&2; exit 1 ;;
esac
if virsh dominfo "${VM_NAME}" >/dev/null 2>&1; then echo "VM ${VM_NAME} already exists" >&2; exit 1; fi
[ ! -e "${VM_DIR}" ] || { echo "${VM_DIR} already exists" >&2; exit 1; }

here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "${VM_DIR}/seed"
curl -fsSL -o "${VM_DIR}/base.img" "${IMAGE_URL}"
echo "${IMAGE_SHA256}  ${VM_DIR}/base.img" | sha256sum --check --strict -

qemu-img convert -O qcow2 "${VM_DIR}/base.img" "${VM_DIR}/vdisk1.img"
qemu-img resize "${VM_DIR}/vdisk1.img" "${VM_DISK}"
rm "${VM_DIR}/base.img"

sed -e "s|@SSH_PUBKEY@|${SSH_PUBKEY}|" -e "s|@TIMEZONE@|${VM_TIMEZONE}|" \
  "${here}/cloud-init.yaml" > "${VM_DIR}/seed/user-data"
printf 'instance-id: %s\nlocal-hostname: %s\n' "${VM_NAME}" "${VM_NAME}" > "${VM_DIR}/seed/meta-data"
docker run --rm -v "${VM_DIR}:/vm" "${ISO_IMAGE}" sh -c \
  'apk add --no-cache xorriso >/dev/null && xorriso -as mkisofs -quiet -o /vm/seed.iso -V cidata -J -r /vm/seed'

cat > "${VM_DIR}/domain.xml" <<XML
<domain type='kvm'>
  <name>${VM_NAME}</name>
  <metadata>
    <vmtemplate xmlns="http://unraid" name="Linux" icon="ubuntu.png" os="ubuntu"/>
  </metadata>
  <memory unit='GiB'>${VM_MEMORY_GIB}</memory>
  <vcpu placement='static'>${VM_VCPUS}</vcpu>
  <os>
    <type arch='x86_64' machine='pc-q35-10.2'>hvm</type>
    <loader readonly='yes' type='pflash'>/usr/share/qemu/ovmf-x64/OVMF_CODE-pure-efi.fd</loader>
    <nvram template='/usr/share/qemu/ovmf-x64/OVMF_VARS-pure-efi.fd'>/etc/libvirt/qemu/nvram/${VM_NAME}_VARS-pure-efi.fd</nvram>
  </os>
  <features><acpi/><apic/></features>
  <!-- migratable='on' hides CPU features QEMU does not know. With 'off' the guest
       saw shadow stacks (CET) without the state needed to switch them between
       processes, and its kernel panicked within half an hour. -->
  <cpu mode='host-passthrough' check='none' migratable='on'>
    <topology sockets='1' dies='1' clusters='1' cores='$((VM_VCPUS / 2))' threads='2'/>
    <cache mode='passthrough'/>
    <feature policy='require' name='topoext'/>
  </cpu>
  <clock offset='utc'>
    <timer name='hpet' present='no'/>
    <timer name='pit' tickpolicy='delay'/>
    <timer name='rtc' tickpolicy='catchup'/>
  </clock>
  <on_poweroff>destroy</on_poweroff>
  <on_reboot>restart</on_reboot>
  <on_crash>restart</on_crash>
  <devices>
    <emulator>/usr/local/sbin/qemu</emulator>
    <disk type='file' device='disk'>
      <driver name='qemu' type='qcow2' cache='none' discard='unmap'/>
      <source file='${VM_DIR}/vdisk1.img'/>
      <target dev='vda' bus='virtio'/>
      <boot order='1'/>
    </disk>
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='${VM_DIR}/seed.iso'/>
      <target dev='sda' bus='sata'/>
      <readonly/>
    </disk>
    <interface type='bridge'>
      <source bridge='${VM_BRIDGE}'/>
      <model type='virtio-net'/>
    </interface>
    <serial type='pty'/>
    <console type='pty'/>
    <channel type='unix'>
      <target type='virtio' name='org.qemu.guest_agent.0'/>
    </channel>
    <panic model='pvpanic'/>
    <rng model='virtio'><backend model='random'>/dev/urandom</backend></rng>
    <memballoon model='virtio'/>
  </devices>
</domain>
XML

virsh define "${VM_DIR}/domain.xml"
virsh autostart "${VM_NAME}"
virsh start "${VM_NAME}"
echo "started; its address: virsh domifaddr ${VM_NAME} --source agent (after the first boot)"
