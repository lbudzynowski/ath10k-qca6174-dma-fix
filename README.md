# QCA6174 protected management TX: isolated DMA-page experiment

Experimental, narrowly scoped driver workaround and reproduction for repeated Intel IOMMU DMAR write faults from Qualcomm Atheros QCA6174 hw3.2 when protected management frames are transmitted. **Not a production or upstream-approved fix.** The primary goal is a reviewable diagnosis and reproducible test, without disabling PMF, WPA3, or Intel IOMMU. Use only a local test system with the exact supported baseline, a rollback path, and a working alternative network connection.

## Tested baseline

| Item | Observed value |
|---|---|
| Computer | Dell Inspiron 5502 |
| Distribution | Ubuntu 26.10, amd64 |
| Kernel | 7.3.0-15-generic (Ubuntu 7.3.0-15.15) |
| PCI device | Qualcomm Atheros QCA6174 [168c:003e], rev 32, Dell subsystem [1028:0310] |
| Driver | ath10k_pci / ath10k_core |
| Firmware | WLAN.RM.4.4.1-00309- api 6, CRC32 0793bcf2 |
| Board file | api 2, CRC32 d2863f91 |
| HTT | 3.87, WMI op 4, HTT op 3 |
| Security | WPA3-SAE CCMP, MFP negotiated; IOMMU DMA and default DMA-FQ tested |
| Secure Boot | Already disabled on the test machine; do not disable Secure Boot to run this experiment. |

A very similar symptom was reported by [James Prestwood, 23 May 2025](https://www.mail-archive.com/ath10k@lists.infradead.org/msg17088.html) and by [Tom Janssens, 22 September 2026](https://lore-kernel.gnuweeb.org/linux-wireless/CAAsBusP02gPx6=i6rYqGr71xkUuCzpkG9ujE=DfuG2Y9qmPfXQ@mail.gmail.com/). Janssens reported a protected incoming Beacon Request trigger with the same firmware and board checksum. Our experiments instead correlated faults with a protected outgoing HTT management TX buffer, including disconnects. They may be related, not necessarily the same root cause.

## Observations

A 42-byte management frame mapped DMA_TO_DEVICE lies in the same 4 KiB IOVA page as a DMAR write-protection error. In the hold experiment the fault occurred **before TX completion and before unmap**, disproving delayed unmap as a sufficient workaround for that instance. Despite software PMF and NO_ENCRYPT, the fault still occurred. With an isolated zeroed page mapped DMA_BIDIRECTIONAL, the instrumented completion reported bytes changed within the frame, no detected non-zero bytes beyond it, and ACK status, with no DMAR during the observed test windows.

| Experiment | Observation |
|---|---|
| Ubuntu proposed 7.3.0-24.24 | DMAR persisted; reverted to 7.3.0-15 |
| Strict DMA vs default DMA-FQ | DMAR persisted with original driver |
| Software PMF | Fault persisted; rejected |
| 5 ms DMA hold | Fault before completion/unmap; rejected |
| Isolated DMA page | No matching fault in observed tests with MFP and IOMMU intact |

The narrow patch checks QCA6174 hw3.2, PCI, the exact 00309 firmware and protected management HTT TX. The original skb stays mapped only as usual for all other frames. For eligible protected management frames it zero-initializes the extra MIC storage, copies into an isolated page, maps that page bidirectionally, and releases/zeros it on completion/error. The DMA mapping is limited to the separate page, **not** broadened to arbitrary skb pages or the whole system. Allocation/mapping failure falls back to the original path and the error may recur. This is a workaround for the observed fault, not a proven correction of firmware internals. See [sanitized evidence](evidence/results.md) and [review limitations](REVIEW.md).

The original diagnostics were performed against the exact Ubuntu source and built against its installed headers. The three historical patches have independent zero-fuzz dry-run validation against that source subset. The public reproduction helpers are new and have syntax/dry-run checks, not independent full hardware testing.

## Reproduce

### 0. Before changing anything

Ensure a local TTY and alternate connectivity, save data, and retain a known-good bootable kernel. **Do not run link tests over your only SSH/network path.** The driver is out of tree, unsigned, and taints the kernel. Do not disable Secure Boot to use it; on Secure Boot systems, do not install unless your own approved signing/testing process is established (not covered here). Do not alter router PMF, IOMMU settings, kernel command line, firmware, or system security settings. No unknown binaries are supplied.

Inspect:

```bash
uname -r
lspci -nnk | grep -A3 -i QCA6174
sudo journalctl -b -k --no-pager | grep -Ei 'ath10k|DMAR:.*fault'
iw dev
mokutil --sb-state
```

Look for the exact kernel and firmware; the interface name and PCI address can differ. The relevant IOMMU group type under `/sys/bus/pci/devices/<PCI address>/iommu_group/type` should be DMA or DMA-FQ. If there is no IOMMU group, stop. The install helper also checks this.

### 1. Optional baseline evidence (original modules)

Clone this repository and run the test from a local TTY. This intentionally disconnects/reconnects the selected Wi-Fi client five times. It does not change the stored connection profile. The output log is filtered, but is still local data; review and redact it before sharing.

```bash
git clone https://github.com/lbudzynowski/ath10k-qca6174-dma-fix.git
cd ath10k-qca6174-dma-fix
# Replace the interface argument with your own Wi-Fi interface.
bash scripts/test-reconnect.sh wlp43s0 | tee baseline.txt
```

Confirm MFP=yes and authorized=yes. If the stock module does not reproduce the fault, negative results can be reported but are not evidence of a repaired fault. Do not broaden the test to a network you do not own/control.

### 2. Build from the signed Ubuntu repository (no root build)

Check that the exact source and headers are available:

```bash
apt-cache policy linux-source-7.3.0 linux-headers-7.3.0-15-generic
sudo apt-get -s install build-essential patch kmod mokutil iw   linux-headers-7.3.0-15-generic=7.3.0-15.15
```

Review the simulation. Install missing dependencies only; do not remove or downgrade unrelated packages. `linux-headers-7.3.0-15` must resolve to the matching package. The build uses the Ubuntu binary source package `linux-source-7.3.0=7.3.0-15.15` (about 190 MB); no deb-src entry is necessary for that package. If this exact source/headers are unavailable, obtain them from an official signed archive or snapshot, or stop. Never relax APT signature checks. The module compiler should match the kernel compiler (original build showed GCC 15.3.0 on both). Install additional compiler/BTF dependencies only if required by the distro headers; a BTF skip due to missing vmlinux was observed in the original build.

```bash
sudo apt-get --no-remove install build-essential patch kmod mokutil iw   linux-headers-7.3.0-15-generic=7.3.0-15.15
bash scripts/build.sh "$HOME/qca6174-dma-work"
```

This downloads the source, extracts the entire ath directory, verifies patch hashes and applies **only** the isolated DMA patch. As in the original release, it sets the module's default Boolean to true in the local build (the raw diagnostic patch defaults to false), then compiles with matching headers. It stops on patch mismatch or version drift; it does not install modules. Outputs and build log are under the chosen new work directory. Check `modinfo -F vermagic` and the SHA256 manifest of the two modules. The original `sw-pmf-failed.patch` and `dma-hold-failed.patch` are negative experimental evidence; **do not install them**.

### 3. Install only the two kernel-version-scoped overrides

Review the helper script before running it. It refuses to overwrite an existing override, refuses unsupported Secure Boot state/device/firmware, checks IOMMU mode and no ath10k module in the current initramfs (requires `lsinitrd`, as used on tested system). It does not modify initramfs, kernel parameters or original modules, or reboot automatically. Use a local test host, not a remote-only machine.

```bash
sudo bash scripts/modules.sh install "$HOME/qca6174-dma-work"
```

Read the printed resolved module paths and save all work. Then reboot manually if the checks pass. The original Ubuntu drivers remain in the kernel directory. No global modprobe config and no DKMS. On reboot into another kernel release the overrides for 7.3.0-15 are not used; do not copy them onto another ABI.

### 4. Verify/test after reboot

```bash
uname -r
cat /sys/module/ath10k_core/parameters/haiyan_dma_bounce
modinfo -n ath10k_core
modinfo -n ath10k_pci
sudo journalctl -b -k -p err --no-pager
bash scripts/test-reconnect.sh wlp43s0 | tee patched.txt
```

Expect Y; both paths under `/lib/modules/7.3.0-15-generic/updates/qca6174-dma-experiment/`; all reconnects complete with PMF retained and no matching DMAR in the test window. A lack of DMAR does not prove that no device writes outside a frame occurred or guarantee future safety. Report any other kernel warnings, disconnects, memory errors, timeout, or missing patch log.

For a separate optional throughput comparison: use the same local `iperf3` server, AP/BSSID, band, signal, and time/traffic conditions before/after. Do not run a permanent daemon; on a trusted LAN test server run `iperf3 -s -p 5209` temporarily. Client, twice each:

```bash
iperf3 -c SERVER_LAN_ADDRESS -p 5209 -t 15 -O 2 -P 4
iperf3 -c SERVER_LAN_ADDRESS -p 5209 -t 15 -O 2 -P 4 -R
```

Stop the temporary server afterwards. The original samples are in the evidence document; they show no obvious penalty but were not controlled enough to claim a speed increase.

## Rollback

From a local TTY or an alternate boot of the same installed system; use the same repository and working files. The helper verifies the two recorded override hashes and removes only those files and its own manifest. It regenerates the module index for 7.3.0-15 and shows original resolution. It does not touch the loaded module until reboot.

```bash
sudo bash scripts/modules.sh rollback
```

Reboot manually after saving work, then confirm original `modinfo -n` paths under the stock `kernel/` tree and absence of `/sys/module/ath10k_core/parameters/haiyan_dma_bounce`. If GUI or network is unavailable, the exact reviewed override directory is `/lib/modules/7.3.0-15-generic/updates/qca6174-dma-experiment`; the original drivers were not replaced. In the unlikely case files have been altered, do not delete arbitrary paths; examine the files/manifest in that directory before manual recovery and run `sudo depmod -a 7.3.0-15-generic`. Keep your working files until the test is fully reverted.

## License and credits

The original patched ath10k source files identify the ISC license; SPDX: ISC. See [LICENSE](LICENSE), [NOTICE](NOTICE.md). Linux kernel as a whole is GPL-2.0-only; original file-specific notices remain unchanged; no firmware or kernel source tarball is redistributed. Local experiment and tests by Łukasz Budzynowski, with AI-assisted analysis (Athena). Thanks to the report authors for documenting the symptoms. Not endorsed by Qualcomm, Ubuntu, or Linux maintainers.
