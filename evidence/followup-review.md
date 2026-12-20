# Follow-up DMA ownership and rollback audit — 2026-12-20

The operator confirms that the same Dell Inspiron 5502 is working well with both local fixes installed. This is qualitative same-device evidence, not an independent hardware test. Historical traces, build, PMF, IOMMU and reconnect results are recorded in [results.md](results.md). No new changes to the working machine were requested for this review.

## Additional static review

Reviewed the archived Ubuntu 7.3.0-15.15 ath10k source subset used for the earlier zero-fuzz patch check. Relevant baseline SHA256:
```
ffe4b957547161ed3a184689f55daa8db378b88248416f5d9e331d310198b506  core.h
e36c575f6ad996d58d1cbbd0b813a9c5f350a068d18fe92882ac397b9ba722c2  core.c
0e201ffc94c0634f0e2e850f2013542dc00ebd948d28cb4a75981d25cbb463bb  htt_tx.c
58d707e349ab6efeb4a447c8f7189a9150a4e4d5d92ce5b8f8209b03e45ac477  txrx.c
37c0f3ac3774f5acd46594f06e20066102f828876e69c2863a52399c6a4073b7  pci.c
a72f51ea1547c45bd4f4030a45f7580f67dec8a9ba1f185b3707d84f893d7443  ce.c
e99b6749933719a39037645385ea88be181b380f1135d62aea07c0b474a8236c  mac.c
68a4fedc3d0cd815c209dda9c0eb3aa3869bd3d35847c633e0c458ba53c320f4  wmi.c
```

| Path | Static observation | Residual risk / limit |
|---|---|---|
| TX preparation | `ath10k_mac_tx_h_fill_cb` clears flags for a new frame. The bounce flag denotes ownership; allocation is a zeroed, exclusive page, map direction and size paired. The union overwrites the cipher field only after selecting the distinct 32-bit HTT TX path. Other cipher consumers are the separate HTT management/WMI paths. The original size guard remains active. | Packed-pointer architecture/alignment not generalized; exact amd64 only. Firmware/board scope checks and cryptographic behavior are limited to the tested environment. |
| Allocation/map failure | If allocation or DMA mapping fails, an allocated but unmapped page is cleared/freed; no bounce flag is set; original mapping is attempted. If that map fails, ID is released. | Fallback can reproduce the original fault. No runtime fault injection of these kernel allocation paths. |
| HIF transmit error | `ath10k_pci_hif_tx_sg` checks ring capacity under the CE lock, reverts gathered entries on failure. In `_ath10k_ce_send_nolock` the write index is published to hardware only for the final nongather entry; the revert path expects an incomplete transfer. The patch unmaps and frees the bounce page on error and releases the pending ID. | This relies on the existing CE submission and error contract, not an independently proven device ordering guarantee. |
| Completion / DISCARD | `ath10k_txrx_tx_unref` obtains the skb and removes its pending ID under tx_lock; duplicate completion for an empty ID is rejected. For the bounce case it unmaps the page before CPU access, counts persistent modifications, clears and frees it once, then handles normal mac80211 status. `HTT_TX_COMPL_STATE_ACK` is 1. | ID reuse/stale completion and firmware performing DMA after completion are existing protocol/ordering assumptions. ACK does not prove correct MIC or absence of all writes. |
| Stop / recovery | `ath10k_core_restart` stops mac80211 queues, drains TX, enters `ath10k_halt` while ON. `ath10k_drain_tx` synchronizes network readers and purges offchannel/WMI work. `ath10k_core_stop` calls HIF stop before HTT stop. PCI HIF stop disables/synchronizes IRQ, disables/synchronizes NAPI, cancels dump work and attempts chip reset before flushing. HTT stop walks pending IDs via the same DISCARD completion function. Startup failure after HIF startup follows the same stop/free ordering. | The original PCI HIF stop does not propagate the return of `ath10k_pci_safe_chip_reset`; therefore the analysis cannot guarantee hardware quiescence if reset fails. Actual failure/restart/suspend concurrency remains untested. Do not equate this static review with absence of memory corruption. |
| Remove / destroy | PCI remove first unregisters the core, which unregisters mac80211; final `ath10k_htt_tx_destroy` frees TX allocations and relies on the previous stop paths having released pending skbs. | No independent hardware test of removal/recovery or WoWLAN races. |

The static review supports the targeted workaround and explains why completion and discard share a release path. It does not certify the firmware or guarantee a final upstream-quality patch. In particular, do not broaden DMA permissions to unrelated allocations or disable IOMMU/PMF.

## Independent rollback experiment

[CI run 50637299091](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/actions/runs/50637299091) at [13c56f25b14c7454e1aa8b13caf39af73e292659](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/tree/13c56f25b14c7454e1aa8b13caf39af73e292659) completed successfully. It compiled the historical default-on variant, extracts stock target modules in a disposable container, stages the two exact overrides and checks actual module-index selection. It invoked the unmodified rollback helper with explicitly injected first-depmod failure and partially successful deletion, checks restored bytes and module resolution, then invokes real rollback and checks original stock hashes and paths. **SUCCESS — full job log inspected.** No module loading or hardware/network test. The actual hardware-gated installer is not invoked in CI and remains subject to independent review. This does not claim that the historical build has been independently installed and booted.

Verified [job 156249340772](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/actions/runs/50637299091/job/156249340772) log: the signed source DEB hash matched `d684cce14481d05dfe8ed90dd14dd040da079eeb32bc64c1a26f7a7c76b5d07c`. Both module vermagic strings were `7.3.0-15-generic SMP preempt mod_unload modversions`. Historical-default core SHA256 `25ef7538df58a63e57836dbc817b1988bdb33386803a62f8f14a9e1ff71ba8a8`; PCI SHA256 `7c87314839d3d343007590e48481fac4e5e57615669e8cc45cc39e39e12d9f7c`. Each injected failure returned failure as intended; both staged SHA256 checks and resolution checks then passed. Final successful rollback verified both original `.ko.zst` SHA256 and original module resolution. Actual log lines confirmed: `Injected depmod failure recovered exact staged overrides`, `Injected partial deletion recovered exact staged overrides`, `ON-DISK ROLLBACK PASS (no module loading, no hardware or network validation)`. No deployment approval inferred.

### Exact Ubuntu source authentication

The archived-file hashes above were independently verified against the signed Ubuntu snapshot source archive in [CI job 156251956989](https://github.com/lbudzynowski/ath10k-qca6174-dma-fix/actions/runs/50638139952/job/156251956989), commit `a3ab3df226002cccdc09aa1aec2c8008907b98de`. The first run failed only because Ubuntu tar's lbzip2 decompressor was missing; the corrected run passed. Full log: source DEB hash OK, core.h, core.c, htt_tx.c, txrx.c, pci.c, ce.c, mac.c, wmi.c all OK (8/8). The job printed the stock HIF stop and safe-reset wrapper; the discarded reset return is confirmed in the exact source. This authenticates the audit input but is not a proof of DMA quiescence. It does not lift the hardware installation gate.


## Same-device follow-up — 2026-12-20

The operator supplied a read-only post-boot check on the original host (Linux 7.3.0-15-generic). The boot journal observation extends from 12:34 to at least 15:47 local time (over three hours). System and user failed-unit lists were empty. These are filtered logs from the original host, not independent hardware reproduction or a new controlled install/rollback test.

`haiyan_dma_bounce=Y`, IOMMU group `DMA-FQ`, station authorized `yes` and MFP `yes`. The supplied filter returned one peer-stats timeout at 12:34:29 and five bounce completions (12:36:34, 12:45:07, 12:52:01, 13:03:10, 15:47:53): all `status=1`, persistent changed-byte counts 2, 1, 2, 2, 2, all `outside=0`. No matching DMAR fault lines were returned. This corroborates the earlier same-device tests but does not prove that no writes occurred outside the payload, that firmware is safe under reset failure, or that protected frames were cryptographically correct. No new hardware installation or stock-module rollback was performed for this observation.
