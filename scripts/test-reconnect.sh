#!/usr/bin/env bash
# SPDX-License-Identifier: ISC
set -euo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# = 1 && -z ${SSH_CONNECTION:-} && -z ${SSH_TTY:-} ]] || die 'Run only at local console: bash scripts/test-reconnect.sh WIFI_INTERFACE'
IF=$1
CONN=$(nmcli -t --escape no -f UUID,DEVICE connection show --active | awk -F: -v iface="$IF" '$2==iface {print $1}')
[[ $CONN =~ ^[0-9a-fA-F-]{36}$ ]] || die 'Wi-Fi is not connected to a saved profile'
[[ $(nmcli -g GENERAL.TYPE device show "$IF") = wifi ]] || die 'Not a Wi-Fi interface'
sudo -v
START=$(date +%s)
cleanup() {
  set +e
  nmcli --wait 30 connection up uuid "$CONN" ifname "$IF" >/dev/null
  printf '\nRelevant kernel log since test start:\n'
  sudo journalctl -b -k --since "@$START" --no-pager |
    grep -Ei 'DMAR:.*fault|PTE Write access|haiyan-bounce|BUG:|WARNING:|peer stats' || true
}
trap cleanup EXIT
for i in {1..5}; do
  printf '\n===== Cycle %s/5 =====\n' "$i"
  station=$(sudo iw dev "$IF" station dump)
  grep -E 'authorized:[[:space:]]+yes' <<< "$station" || die 'Not authorized'
  grep -E 'MFP:[[:space:]]+yes' <<< "$station" || die 'MFP not negotiated'
  nmcli --wait 15 device disconnect "$IF"
  sleep 2
  nmcli --wait 30 connection up uuid "$CONN" ifname "$IF"
  sleep 3
done
# No profile or network security settings written. EXIT trap reconnects/prints log.
