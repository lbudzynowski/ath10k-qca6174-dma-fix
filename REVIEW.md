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
