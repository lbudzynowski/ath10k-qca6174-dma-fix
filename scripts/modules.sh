#!/usr/bin/env bash
# SPDX-License-Identifier: ISC
# Historical persistence experiment. NOT an approved production installation.
set -euo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
K=7.3.0-15-generic
DEST="/lib/modules/$K/updates/qca6174-dma-experiment"
STOCK="/lib/modules/$K/kernel/drivers/net/wireless/ath/ath10k"
[[ $EUID = 0 && $# -ge 1 ]] || die 'Usage: sudo bash scripts/modules.sh install WORK_DIRECTORY --historical-experiment | rollback'
mods=(ath10k_core ath10k_pci)
source /etc/os-release
[[ $ID = ubuntu && $VERSION_CODENAME = stonking && $(dpkg --print-architecture) = amd64 ]] || die 'Unsupported system'
for m in "${mods[@]}"; do test -f "$STOCK/$m.ko.zst" || die "Stock module missing: $m"; done
verify_manifest() {
  [[ -f SHA256SUMS && ! -L SHA256SUMS ]] || die 'Missing or unsafe manifest'
  [[ $(wc -l < SHA256SUMS) = 2 ]] || die 'Unexpected manifest size'
  for m in "${mods[@]}"; do
    [[ -f "$m.ko" && ! -L "$m.ko" ]] || die 'Missing or unsafe module file'
    grep -Eq "^[0-9a-f]{64}  ${m}[.]ko$" SHA256SUMS || die 'Unexpected manifest entries'
  done
  sha256sum --strict -c SHA256SUMS
}
stock_selected() {
  for m in "${mods[@]}"; do
    [[ $(realpath "$(modinfo -k "$K" -n "$m")") = "$(realpath "$STOCK/$m.ko.zst")" ]] || return 1
  done
}
verify_owned() {
  [[ -d "$DEST" && ! -L "$DEST" && $(stat -c '%u:%a' "$DEST") = 0:755 ]] || die 'Unexpected override directory ownership/mode'
  [[ $(find "$DEST" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort) = $'SHA256SUMS\nath10k_core.ko\nath10k_pci.ko' ]] || die 'Unexpected override directory files'
  for f in SHA256SUMS ath10k_core.ko ath10k_pci.ko; do
    [[ -f "$DEST/$f" && ! -L "$DEST/$f" && $(stat -c '%u:%a' "$DEST/$f") = 0:644 ]] || die 'Unexpected file ownership/mode'
  done
  (cd "$DEST" && verify_manifest)
}
case $1 in
 install)
  [[ $# = 3 && $3 = --historical-experiment && $(uname -r) = "$K" ]] || die 'This is an opt-in historical experiment on the exact tested kernel, not general deployment'
  [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] || die 'Invoke via sudo from the unprivileged builder account'
  [[ ! -e "$DEST" && ! -L "$DEST" ]] || die 'An override already exists; stop'
  [[ $(mokutil --sb-state) = *'SecureBoot disabled'* ]] || die 'Secure Boot not confirmed already disabled; stop, do not weaken security'
  mapfile -t devices < <(for d in /sys/bus/pci/devices/*; do
    if [[ $(cat "$d/vendor") = 0x168c && $(cat "$d/device") = 0x003e && $(cat "$d/revision") = 0x32 && $(cat "$d/subsystem_vendor") = 0x1028 && $(cat "$d/subsystem_device") = 0x0310 ]]; then printf '%s\n' "$d"; fi
  done)
  [[ ${#devices[@]} = 1 ]] || die 'Expected exactly one tested QCA6174 Dell PCI subsystem'
  dev=${devices[0]}
  group=$(cat "$dev/iommu_group/type")
  [[ $group = DMA || $group = DMA-FQ ]] || die 'IOMMU mode not as expected'
  logs=$(journalctl -b -k --no-pager)
  grep -F "ath10k_pci ${dev##*/}: firmware ver WLAN.RM.4.4.1-00309- api 6" <<< "$logs" | grep -F 'crc32 0793bcf2' || die 'Cannot confirm tested firmware CRC32/name'
  grep -F "ath10k_pci ${dev##*/}: board_file api 2" <<< "$logs" | grep -F 'crc32 d2863f91' || die 'Cannot confirm tested board CRC32'
  command -v lsinitrd >/dev/null || die 'Need lsinitrd to check current initramfs; stop'
  contents=$(lsinitrd "/boot/initrd.img-$K")
  if grep -qi ath10k <<< "$contents"; then die 'ath10k in initramfs: unsupported installation path'; fi
  stock_selected || die 'Existing override; stop'
  # Read as builder, never as root from mutable/untrusted input paths.
  # Verify the exact copied bytes INSIDE a root-only staging directory.
  build=$(runuser -u "$SUDO_USER" -- realpath -e -- "$2/ath/ath10k")
  stage=$(mktemp -d /var/tmp/qca6174-stage.XXXXXXXX)
  installed=0
  undo_install() {
    local rc=$?
    set +e
    if [[ $installed = 1 ]]; then
      rm -f -- "$DEST/ath10k_core.ko" "$DEST/ath10k_pci.ko" "$DEST/SHA256SUMS"
      rmdir "$DEST"
      depmod -a "$K" || printf 'CRITICAL: depmod failed; repair from local recovery console before reboot.\n' >&2
    fi
    rm -f -- "$stage/ath10k_core.ko" "$stage/ath10k_pci.ko" "$stage/SHA256SUMS"
    rmdir "$stage"
    return "$rc"
  }
  trap undo_install EXIT
  for f in SHA256SUMS ath10k_core.ko ath10k_pci.ko; do
    runuser -u "$SUDO_USER" -- cat -- "$build/$f" > "$stage/$f"
    chmod 0644 "$stage/$f"
  done
  (cd "$stage" && verify_manifest)
  for m in "${mods[@]}"; do
    [[ $(modinfo -F vermagic "$stage/$m.ko") = "$K "* ]] || die 'ABI mismatch'
  done
  modinfo -p "$stage/ath10k_core.ko" | grep '^haiyan_dma_bounce:' || die 'Wrong core module'
  mkdir -p -- "$(dirname "$DEST")"
  mkdir -m 0755 -- "$DEST"
  installed=1
  for f in SHA256SUMS ath10k_core.ko ath10k_pci.ko; do install -m 0644 "$stage/$f" "$DEST/$f"; done
  verify_owned
  depmod -a "$K"
  for m in "${mods[@]}"; do
    [[ $(realpath "$(modinfo -k "$K" -n "$m")") = "$(realpath "$DEST/$m.ko")" ]] || die "Override resolution failed: $m"
    modinfo -k "$K" -n "$m"
  done
  installed=0
  printf 'Installed exactly two historical experimental overrides. Reboot manually only when ready.\n'
  ;;
 rollback)
  [[ $# = 1 ]] || die 'rollback takes no extra argument'
  verify_owned
  # Keep a root-private copy outside the module tree until indexing succeeds.
  stage=$(mktemp -d /var/tmp/qca6174-rollback.XXXXXXXX)
  cp -a -- "$DEST" "$stage/original"
  # Arm recovery BEFORE the first destructive action, including partial deletion.
  restore_on_failure() {
    local rc=$?
    set +e
    if [[ $rc != 0 ]]; then
      if [[ ! -e "$DEST" && ! -L "$DEST" ]]; then mkdir -m 0755 -- "$DEST"; fi
      if [[ -d "$DEST" && ! -L "$DEST" && $(stat -c '%u:%a' "$DEST") = 0:755 ]]; then
        for f in SHA256SUMS ath10k_core.ko ath10k_pci.ko; do
          install -m 0644 "$stage/original/$f" "$DEST/$f" || printf 'CRITICAL: failed restoring %s\n' "$f" >&2
        done
        depmod -a "$K" || printf 'CRITICAL: depmod failed; repair before reboot.\n' >&2
      fi
      printf 'Rollback incomplete; root-private recovery copy retained at %s/original. Inspect before reboot.\n' "$stage" >&2
    fi
    return "$rc"
  }
  trap restore_on_failure EXIT
  rm -- "$DEST/ath10k_core.ko" "$DEST/ath10k_pci.ko" "$DEST/SHA256SUMS"
  rmdir "$DEST"
  depmod -a "$K"
  stock_selected || die 'Rollback index does not select stock modules'
  trap - EXIT
  rm -- "$stage/original/ath10k_core.ko" "$stage/original/ath10k_pci.ko" "$stage/original/SHA256SUMS"
  rmdir "$stage/original" "$stage"
  for m in "${mods[@]}"; do modinfo -k "$K" -n "$m"; done
  printf 'Stock modules restored on disk. Reboot manually when ready.\n'
  ;;
 *) die 'Invalid command';;
esac
