# QCA6174 protected management TX: isolated DMA-page experiment

Experimental, narrowly scoped driver workaround and reproduction for repeated Intel IOMMU DMAR write faults from Qualcomm Atheros QCA6174 hw3.2 when protected management frames are transmitted. **Not a production or upstream-approved fix.** The primary goal is a reviewable diagnosis and reproducible test, without disabling PMF, WPA3, or Intel IOMMU. Use only a local test system with the exact supported baseline, a rollback path, and a working alternative network connection.

**Review status (2026-12-20):** independent review approves sharing a limited research observation, not installation. Clean-source compilation of the default-off experimental patch succeeded in isolated CI. **Do not install based on this note; this is not an approved fix.** Physical hardware validation and working-network rollback are outstanding; container on-disk rollback has passed.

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

The historical patch checks QCA6174 hw3.2, PCI, the 00309 firmware version string and protected management HTT TX; it does not check the board/subsystem CRC within the driver. The experimental install helper is stricter and checks the exact observed Dell PCI subsystem plus logged firmware/board CRC32. The original skb stays mapped only as usual for all other frames. For eligible protected management frames it zero-initializes the extra MIC storage, copies into an isolated page, maps that page bidirectionally, and releases/zeros it on completion/error. The DMA mapping is limited to the separate page, **not** broadened to arbitrary skb pages or the whole system. Allocation/mapping failure falls back to the original path and the error may recur. This is a workaround for the observed fault, not a proven correction of firmware internals. See [sanitized evidence](evidence/results.md) and [review limitations](REVIEW.md).

The original diagnostics were performed against the exact Ubuntu source and built against its installed headers. The three historical patches have independent zero-fuzz dry-run validation against that source subset. The public reproduction helpers have syntax/dry-run checks, not independent full hardware testing. [GitHub-hosted CI run 50626754611/job 156216305764](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/actions/runs/50626754611/job/156216305764) compiled the default-off isolated-page patch from the signed Ubuntu snapshot `20261220T100000Z` (source and headers `7.3.0-15.15`) with zero-fuzz patch application, matching `7.3.0-15-generic` vermagic and the experimental module parameter present. The [CI revision](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/tree/8089f98a1b48106e53f72b2f52c952b6071f0513) differs from the [reviewed patch revision](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/tree/ee0bd5c2b3a08be1ffc6044890cf8724e3f0465d) only by a workflow file. Compiler-name and pahole warnings and BTF skip did not prevent successful compilation. CI did not load either module, test the installer, exercise the historical default-on build, or access hardware.


Same-host follow-up (2026-12-20): over three hours of current-boot logs, five bounce completions with `status=1`, `outside=0`, one peer-stats timeout at startup, and no matching DMAR faults. PMF remained enabled, IOMMU remained `DMA-FQ`. [Details](evidence/followup-review.md). Exact source comparison and container rollback checks passed; physical installer, stock network restoration and DMA quiescence remain review gates.

**Follow-up:** [Independent historical-default build and actual on-disk rollback test](evidence/followup-review.md) passed, including recovery from injected depmod failure and partial deletion. This does not test the physical network or live installer. Static DMA teardown audit and its limitations are included; installation remains subject to independent review.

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
# Record the exact revision; independently reviewed revision must be supplied by the reviewer.
git rev-parse HEAD
# Replace the interface argument with your own Wi-Fi interface.
bash scripts/test-reconnect.sh wlp43s0 | tee baseline.txt
```

Confirm MFP=yes and authorized=yes. If the stock module does not reproduce the fault, negative results can be reported but are not evidence of a repaired fault. Do not broaden the test to a network you do not own/control.

### 2. Build from the signed Ubuntu repository (no root build)

The operator originally downloaded the exact binary source from the signed Ubuntu stonking archive. Archive availability for the exact source and headers was independently verified by the successful CI job using snapshot `20261220T100000Z`. The official [Ubuntu snapshot service](https://snapshot.ubuntu.com/) documents APT snapshot selection. If the live archive no longer lists the exact version, use a disposable, isolated test installation only: in every official Ubuntu deb822 source stanza for the required stonking pockets, set `Snapshot: 20261220T100000Z` (see [Ubuntu snapshot documentation](https://ubuntu.com/os/docs/latest/how-to/software/updates/snapshot-service/#configuring-the-snapshot-service-for-specific-repositories)). Preserve Signed-By, disable unrelated repositories in that disposable environment, and run `sudo apt update`. Inspect the snapshot URL and exact versions in `apt-cache policy` before using any helper. Keep the same pinned stanzas for ALL policy, dependency, download, source, and simulation steps; never mix the live indexes into this build. If the signed snapshot does not contain them, stop. Do not pin your daily-use system to an old snapshot. Do not mix versions or bypass APT verification. The expected source archive is `linux-source-7.3.0_7.3.0-15.15_all.deb` in the Ubuntu main linux package pool. The fetched source DEB SHA256 is `d684cce14481d05dfe8ed90dd14dd040da079eeb32bc64c1a26f7a7c76b5d07c` (CI log). Independent physical runtime tests and working-network rollback remain unresolved.

Check that the exact source and headers are available:

```bash
apt-cache policy linux-source-7.3.0 linux-headers-7.3.0-15-generic
sudo apt-get -s install build-essential git patch kmod mokutil iw network-manager dracut-core util-linux   linux-headers-7.3.0-15-generic=7.3.0-15.15
```

Review the simulation. Install missing dependencies only; do not remove or downgrade unrelated packages. `linux-headers-7.3.0-15` must resolve to the matching package. The build uses the Ubuntu binary source package `linux-source-7.3.0=7.3.0-15.15` (about 190 MB); no deb-src entry is necessary for that package. If this exact source/headers are unavailable, obtain them from an official signed archive or snapshot, or stop. Never relax APT signature checks. The tested dracut-based system supplied `lsinitrd` (provided by the dracut tooling); check `command -v lsinitrd` and the package simulation before installing any tooling. Do not replace the system initramfs generator just for this test. The module compiler should match the kernel compiler (original build showed GCC 15.3.0 on both). Install additional compiler/BTF dependencies only if required by the distro headers; a BTF skip due to missing vmlinux was observed in the original build.

```bash
sudo apt-get --no-remove install build-essential git patch kmod mokutil iw network-manager dracut-core util-linux   linux-headers-7.3.0-15-generic=7.3.0-15.15
bash scripts/build.sh "$HOME/qca6174-dma-work"
```

This downloads the source, extracts the entire ath directory, verifies patch hashes and applies **only** the isolated DMA patch. It compiles with matching headers and leaves the Boolean OFF by default. To reproduce the historical persistence build, only after independent technical review, invoke the build with an additional `--historical-persistent-default` in a **different new directory**. The resulting build changes the one original default declaration (false to true), as tested historically; it is not proposed as a safe default for general systems. It stops on patch mismatch or version drift; it does not install modules. Outputs and build log are under the chosen new work directory. Check `modinfo -F vermagic` and the SHA256 manifest of the two modules. The original `sw-pmf-failed.patch` and `dma-hold-failed.patch` are negative experimental evidence; **do not install them**.

### 3. Historical installation method — gated pending review

**Installation remains STOP. Do not run this section on the basis of this note.** Independent technical approval of the exact revision and the local test/rollback environment is required. It documents the historical persistence experiment. Review the helper script before running it. It refuses to overwrite an existing override, refuses unsupported Secure Boot state/device/firmware, checks IOMMU mode and no ath10k module in the current initramfs (requires `lsinitrd`, as used on tested system). It does not modify initramfs, kernel parameters or original modules, or reboot automatically. Use a local test host, not a remote-only machine.

```bash
# Only after independent review, on the exact historical baseline:
bash scripts/build.sh "$HOME/qca6174-dma-persistent-work" --historical-persistent-default
sudo bash scripts/modules.sh install "$HOME/qca6174-dma-persistent-work" --historical-experiment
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

From a local TTY or an alternate boot of the same installed system; use the same repository and working files. The helper verifies root ownership, exact paths, modes and the two recorded hashes and removes only those files and its own manifest. A root-private recovery copy is retained if module index regeneration or resolution fails. It regenerates the module index for 7.3.0-15 and shows original resolution. It does not touch the loaded module until reboot.

```bash
sudo bash scripts/modules.sh rollback
```

Reboot manually after saving work, then confirm original `modinfo -n` paths under the stock `kernel/` tree and absence of `/sys/module/ath10k_core/parameters/haiyan_dma_bounce`. If GUI or network is unavailable, the exact reviewed override directory is `/lib/modules/7.3.0-15-generic/updates/qca6174-dma-experiment`; the original drivers were not replaced. In the unlikely case files have been altered, do not delete arbitrary paths; examine the files/manifest in that directory before manual recovery and run `sudo depmod -a 7.3.0-15-generic`. Keep your working files until the test is fully reverted.

## License and credits

The original patched ath10k source files identify the ISC license; SPDX: ISC. See [LICENSE](LICENSE), [NOTICE](NOTICE.md). Linux kernel as a whole is GPL-2.0-only; original file-specific notices remain unchanged; no firmware or kernel source tarball is redistributed. Local experiment and tests by Łukasz Budzynowski, with AI-assisted analysis (Athena). Thanks to the report authors for documenting the symptoms. Not endorsed by Qualcomm, Ubuntu, or Linux maintainers.
