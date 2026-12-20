# Sanitized evidence, 20 December 2026

Manually reduced terminal logs; machine/SSID/MAC/IP and unrelated records omitted. PCI BDF is a hardware bus location, not a network address. These are historical observations from a single host, not a new independent execution or general claim.

## Original fault and mapping correlation

    dma_map_phys: 0000:2b:00.0 dir=TO_DEVICE dma_addr=fdfecb38 size=42
    DMAR: [DMA Write NO_PASID] Request device [0000:2b:00.0] fault addr 0xfdfec000 [fault reason 0x05] PTE Write access is not set

The aggregate trace showed a mapping in the faulted page; a later targeted hold experiment established the ordering more precisely.

## Failed DMA hold test

    [32098.369022] haiyan-hold: map id=0 dma=0x00000000ff3bb5b8 len=42
    [32098.369674] DMAR: [DMA Write NO_PASID] Request device [0000:2b:00.0] fault addr 0xff3bb000 [fault reason 0x05] PTE Write access is not set
    [32098.369703] haiyan-hold: begin id=0 dma=0x00000000ff3bb5b8 len=42 status=1 hold=5 ms
    [32098.374655] haiyan-hold: unmap id=0 dma=0x00000000ff3bb5b8 status=1

Same IOVA page. Fault precedes completion and unmap. There is no need to delay unmapping to explain this particular fault. With software PMF, diagnostics logged FC=40c0/40d0, SW=1, lengths 42/46, followed by DMAR. Both patches rejected.

## Successful isolated-page experiment

One of six matched pairs in strict DMA mode:

    [32956.712099] haiyan-bounce: map id=0 dma=0x00000000ff55c000 len=42
    [32956.712291] haiyan-bounce: complete id=0 dma=0x00000000ff55c000 status=1 changed=1 outside=0

Default DMA-FQ after reboot, five successful disconnect/reconnect cycles, six matching maps/completions (including cleanup). Each station result was authorized=yes and MFP=yes. All six completion records: status=1 changed=1 outside=0; no DMAR during observed experiment logs; independent peer-stats timeout observed.

Initial isolated page attempt: one completion. Strict DMA: six completions. Throughput test window: two completions (one length 46, one 42, changed=3 outside=0). Default DMA-FQ: six completions. All had status 1 (HTT_TX_COMPL_STATE_ACK in tested htt.h). The page is initialized with zero and compared after unmap, so outside=0 means no detectable nonzero bytes beyond frame, not proof no write occurred. ACK does not prove protected-frame cryptographic correctness.

After installing release-build overrides and reboot, parameter haiyan_dma_bounce=Y, both original-package drivers retained, modinfo selected overrides for exact kernel and no DMAR appeared in the boot error sample. No long-term safety proof. Peer stats timeout remains a separate issue.

## iperf3 receiver measurements (Mbit/s)

Same test length 15 s, omission 2 s, 4 flows. LAN server manually started, reverse direction used for download. AP/BSSID, traffic and RF environment not controlled; historical repetitions insufficient for causal inference.

| | Original 1 | Original 2 | Patched 1 | Patched 2 |
|---|---:|---:|---:|---:|
| Upload | 265 | 303 | 282 | 300 |
| Download | 159 | 269 | 371 | 504 |
| Upload TCP retransmits (sender) | 13 | 0 | 252 | 192 |
| Download TCP retransmits (sender) | 318 | 481 | 1613 | 849 |

No clear degradation of throughput in these samples. Higher retransmissions in patched run, changed AP/conditions possible; no causal improvement claimed. Do not treat this as a benchmark or guaranteed performance.

## Validation scope

All three historical patches dry-run with --fuzz=0 separately against the extracted exact Ubuntu ath10k source. Build and live results on one Dell Inspiron 5502. Local release used default bool true, external module build against 7.3.0-15-generic. Module compiler matched GCC 15.3.0; BTF omitted due to missing vmlinux; unsigned external modules taint kernel. No evidence of upstream validation. Public helpers use a separately named override path to avoid touching other installations.
