#!/usr/bin/env bash
# SPDX-License-Identifier: ISC
set -euo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ ($# = 1 || ($# = 2 && $2 = --historical-persistent-default)) && $EUID != 0 ]] || die 'Usage (unprivileged): bash scripts/build.sh NEW_WORK_DIRECTORY [--historical-persistent-default]'
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source /etc/os-release
K=7.3.0-15-generic
version=7.3.0-15.15
[[ $ID = ubuntu && $VERSION_CODENAME = stonking && $(uname -r) = "$K" && $(dpkg --print-architecture) = amd64 ]] || die 'Only builds on tested baseline.'
[[ $(dpkg-query -W -f='${db:Status-Status} ${Version}' "linux-headers-$K") = "installed $version" ]] || die 'Wrong headers'
[[ $(dpkg-query -W -f='${db:Status-Status} ${Version}' "linux-modules-$K") = "installed $version" ]] || die 'Wrong module package'
test -r "/lib/modules/$K/build/Module.symvers" || die 'Missing matching Module.symvers'
(cd "$repo" && sha256sum -c SHA256SUMS)
test ! -e "$1" || die 'Use a new work directory'
mkdir -p -- "$1"
work=$(cd -- "$1" && pwd)
cd "$work"
apt download "linux-source-7.3.0=$version"
shopt -s nullglob
debs=( linux-source-*.deb )
[[ ${#debs[@]} = 1 ]] || die 'Expected exactly one source package'
[[ $(dpkg-deb -f "${debs[0]}" Version) = "$version" ]] || die 'Wrong source version'
sha256sum -- "${debs[0]}" > source-deb.sha256
dpkg-deb -x "${debs[0]}" unpacked
mapfile -t tarballs < <(find unpacked -type f -name 'linux-source-*.tar.*')
[[ ${#tarballs[@]} = 1 ]] || die 'Expected exactly one kernel tarball'
tar -xf "${tarballs[0]}" --wildcards '*/drivers/net/wireless/ath/*'
mapfile -t sources < <(find "$work" -type f -path '*/drivers/net/wireless/ath/ath10k/htt_tx.c')
[[ ${#sources[@]} = 1 ]] || die 'Expected exactly one extracted ath10k tree'
cp -a "$(dirname "$(dirname "${sources[0]}")")" "$work/ath"
cd "$work/ath/ath10k"
patch --dry-run --fuzz=0 -p1 < "$repo/patches/isolated-dma.patch"
patch --fuzz=0 -p1 < "$repo/patches/isolated-dma.patch"
# Exact release-build change observed after the experimental tests.
[[ $(grep -xc 'bool ath10k_haiyan_dma_bounce;' core.c) = 1 ]] || die 'Expected one module default declaration'
if [[ ${2:-} = --historical-persistent-default ]]; then
  sed -i 's/^bool ath10k_haiyan_dma_bounce;$/bool ath10k_haiyan_dma_bounce = true;/' core.c
fi
make -C "/lib/modules/$K/build" M="$PWD" -j"${JOBS:-4}" modules 2>&1 | tee "$work/build.log"
for m in ath10k_core ath10k_pci; do
  [[ $(modinfo -F vermagic "./$m.ko") = "$K "* ]] || die "Module ABI mismatch: $m"
done
modinfo -p ./ath10k_core.ko | grep '^haiyan_dma_bounce:' || die 'Missing experimental parameter'
sha256sum ath10k_core.ko ath10k_pci.ko > SHA256SUMS
printf 'Build complete, no modules installed. %s\n' "$PWD"
