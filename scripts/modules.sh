#!/usr/bin/env bash
# SPDX-License-Identifier: ISC
set -euo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
K=7.3.0-15-generic
DEST="/lib/modules/$K/updates/qca6174-dma-experiment"
STOCK="/lib/modules/$K/kernel/drivers/net/wireless/ath/ath10k"
[[ $EUID = 0 && $# -ge 1 ]] || die 'Usage: sudo bash scripts/modules.sh install WORK_DIRECTORY | rollback'
mods=(ath10k_core ath10k_pci)
source /etc/os-release
[[ $ID = ubuntu && $VERSION_CODENAME = stonking && $(dpkg --print-architecture) = amd64 ]] || die 'Unsupported system'
for m in "${mods[@]}"; do
  test -f "$STOCK/$m.ko.zst" || die "Stock module missing: $m"
done
verify_manifest() {
  [[ -f SHA256SUMS && ! -L SHA256SUMS ]] || die 'Missing or unsafe manifest'
  [[ $(wc -l < SHA256SUMS) = 2 ]] || die 'Unexpected manifest size'
  for m in "${mods[@]}"; do
    [[ -f "$m.ko" && ! -L "$m.ko" ]] || die 'Missing or unsafe module file'
    grep -Eq "^[0-9a-f]{64}  ${m}[.]ko$" SHA256SUMS || die 'Unexpected manifest entries'
  done
  sha256sum --strict -c SHA256SUMS
}
case $1 in
 install)
  [[ $# = 2 && $(uname -r) = "$K" ]] || die 'Run only on the exact tested kernel'
  [[ ! -e "$DEST" && ! -L "$DEST" ]] || die 'An override already exists; stop'
  [[ $(mokutil --sb-state) = *'SecureBoot disabled'* ]] || die 'Secure Boot not confirmed already disabled; stop, do not weaken security'
  mapfile -t devices < <(for d in /sys/bus/pci/devices/*; do
    if [[ $(cat "$d/vendor") = 0x168c && $(cat "$d/device") = 0x003e && $(cat "$d/revision") = 0x32 ]]; then printf '%s\n' "$d"; fi
  done)
  [[ ${#devices[@]} = 1 ]] || die 'Expected exactly one tested QCA6174 PCI device'
  dev=${devices[0]}
  group=$(cat "$dev/iommu_group/type")
  [[ $group = DMA || $group = DMA-FQ ]] || die 'IOMMU mode not as expected'
  logs=$(journalctl -b -k --no-pager)
  grep -F "ath10k_pci ${dev##*/}: firmware ver WLAN.RM.4.4.1-00309- api 6" <<< "$logs" || die 'Cannot confirm tested firmware in current boot'
  command -v lsinitrd >/dev/null || die 'Need lsinitrd to check current initramfs; stop'
  contents=$(lsinitrd "/boot/initrd.img-$K")
  if grep -qi ath10k <<< "$contents"; then die 'ath10k in initramfs: unsupported installation path'; fi
  build=$(cd "$2/ath/ath10k" && pwd)
  (cd "$build" && verify_manifest)
  for m in "${mods[@]}"; do
    [[ $(realpath "$(modinfo -k "$K" -n "$m")") = "$(realpath "$STOCK/$m.ko.zst")" ]] || die "Already overridden: $m"
    [[ $(modinfo -F vermagic "$build/$m.ko") = "$K "* ]] || die 'ABI mismatch'
  done
  modinfo -p "$build/ath10k_core.ko" | grep '^haiyan_dma_bounce:' || die 'Wrong core module'
  mkdir -p "$DEST"
  undo_install() { rm -f -- "$DEST/ath10k_core.ko" "$DEST/ath10k_pci.ko" "$DEST/SHA256SUMS"; rmdir "$DEST" || true; depmod -a "$K" || true; }
  trap undo_install EXIT
  for m in "${mods[@]}"; do install -m 0644 "$build/$m.ko" "$DEST/$m.ko"; done
  (cd "$DEST" && sha256sum ath10k_core.ko ath10k_pci.ko > SHA256SUMS)
  depmod -a "$K"
  for m in "${mods[@]}"; do
    [[ $(realpath "$(modinfo -k "$K" -n "$m")") = "$(realpath "$DEST/$m.ko")" ]] || die "Override resolution failed: $m"
    modinfo -k "$K" -n "$m"
  done
  trap - EXIT
  printf 'Installed exactly two overrides. Reboot manually when ready.\n'
  ;;
 rollback)
  [[ $# = 1 ]] || die 'rollback takes no extra argument'
  test -d "$DEST" || die 'Override directory not found'
  (cd "$DEST" && verify_manifest)
  # Restrict removal to the files installed by this script.
  [[ $(find "$DEST" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort) = $'SHA256SUMS\nath10k_core.ko\nath10k_pci.ko' ]] || die 'Unexpected override directory files; inspect manually'
  rm -- "$DEST/ath10k_core.ko" "$DEST/ath10k_pci.ko" "$DEST/SHA256SUMS"
  rmdir "$DEST"
  depmod -a "$K"
  for m in "${mods[@]}"; do
    [[ $(realpath "$(modinfo -k "$K" -n "$m")") = "$(realpath "$STOCK/$m.ko.zst")" ]] || die "Stock resolution mismatch: $m"
    modinfo -k "$K" -n "$m"
  done
  printf 'Stock modules restored on disk. Reboot manually when ready.\n'
  ;;
 *) die 'Invalid command';;
esac
