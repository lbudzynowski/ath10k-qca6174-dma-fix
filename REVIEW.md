# Technical review request

This is an experimental reproduction, not a security advisory or proposed final merge. Please check the patch against the exact source and current upstream before considering it for the kernel.

1. Does the isolated-page DMA ownership and direction pairing obey DMA API rules for all completion/error/teardown paths, including discard, recovery, pending TX cleanup and suspend?
2. Audit the packed skb control block and its union with ucast_cipher for size/architecture alignment and preservation of semantics. The supported build is only amd64.
3. Is the fw/target/PCI/mgmt/protected-frame scope sufficiently narrow? Is hardware-generated CCMP MIC handling valid for all selected frame classes, including off-channel?
4. Is the page allocation, fallback and clearing strategy appropriate? The fallback deliberately preserves the stock behavior and can again produce faults; a production change may need a different fallback. DMA_BIDIRECTIONAL grants write permission only inside the isolated page. That is not equivalent to establishing absence of memory corruption or correctness of wireless encryption.
5. The byte comparison after unmap detects persistent differences only; nonzero bytes outside the payload would be detected, but a write subsequently restored or writing zero is invisible. ACK indicates acknowledged TX, not a packet capture of correct MIC/protection.
6. Need controlled A/B, more long-suspend/roam/reconnect tests on additional devices, repeated runs, check of the peer-stats timeout, and an independent reviewer. The two cited reports have different stimuli; do not identify their underlying causes as proven identical.
7. For upstream review, turn the result into a concise evidence report and, if warranted, a clean RFC patch to linux-wireless/ath10k via plain-text inline email. Neither this repository nor the experimental diagnostic instrumentation is upstream acceptance.

The two other patches are independent alternatives, not prerequisites, and failed on the tested device. Do not combine them with isolated-dma.patch.

## Follow-up analysis of the archived exact Ubuntu ath10k source

A static scan of all uses of `ucast_cipher` in the archived ath10k tree found the TX control-block field filled by `ath10k_mac_tx_h_fill_cb` in mac.c, then read in the separate `ath10k_htt_mgmt_tx` and WMI management TX paths (htt_tx.c, wmi.c). The isolated page is selected in `ath10k_htt_tx_32` after the protected-management-frame test. The original source includes `BUILD_BUG_ON(sizeof(struct ath10k_skb_cb) > IEEE80211_TX_INFO_DRIVER_DATA_SIZE)` in core.h's ATH10K_SKB_CB helper. The historical amd64 module build succeeded with this guard compiled; this is not an independent build of a fresh checkout. The packed pointer/union still needs reviewer scrutiny, especially architecture/alignment and any later consumers.

Normal completion removes the pending ID and decrements pending under tx_lock before unmapping in ath10k_txrx_tx_unref. The original ath10k_htt_tx_stop calls ath10k_htt_flush_tx_queue, whose idr_for_each callback calls ath10k_txrx_tx_unref with DISCARD. Core stop calls ath10k_hif_stop before ath10k_htt_tx_stop; startup failure calls ath10k_htt_tx_free, which calls stop and destroy. This is static evidence that the stop/discard path reaches the same unmap; the final core destroy calls ath10k_htt_tx_destroy directly, so correctness depends on prior stop and device quiescence. It does NOT prove all recovery/race/suspend paths are safe. Forced recovery, concurrent completion and actual hardware DMA ordering have not been independently tested.

The compile helper now leaves the experimental parameter OFF by default; the historical persistence build requires a deliberate option. The installation helper confines the supported test environment to the observed Dell PCI subsystem and logged firmware/board CRC32, checks the exact two modules after staging them as root, and retains a recovery copy on rollback-index failure. CRC32 and SHA256 manifests are integrity checks, not code signatures or a guarantee of trusted origin.
