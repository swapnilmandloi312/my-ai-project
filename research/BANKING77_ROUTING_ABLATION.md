# Adaptive routing: BANKING77 external data replication

This is a closed-set offline classification experiment, not a banking service, an LLM benchmark or a production authorization. We asked whether the calibrated shortcut preserves fixed-classifier accuracy while making fewer local model calls. An ablation removes calibration to test whether it added value.

## Inputs and reproduction

Source: BANKING77 © PolyAI Limited ([CC BY 4.0](https://github.com/PolyAI-LDN/task-specific-datasets/blob/57ec275d8078af65b7731c2a98be812d844a6d6b/LICENSE)), introduced by [Casanueva et al. (2020)](https://arxiv.org/abs/2003.04807). Download the original [training CSV](https://github.com/PolyAI-LDN/task-specific-datasets/blob/57ec275d8078af65b7731c2a98be812d844a6d6b/banking_data/train.csv) and [test CSV](https://github.com/PolyAI-LDN/task-specific-datasets/blob/57ec275d8078af65b7731c2a98be812d844a6d6b/banking_data/test.csv) from this pinned revision. Raw prompts are not mirrored here. With Python 3.12 or later and no extra dependencies:

    python3 -m unittest -v intelligence.test_banking_routing_v1
    python3 -m intelligence.banking_routing_v1 /path/to/train.csv /path/to/test.csv

The CLI verifies both upstream Git blob hashes. It uses four separable intents and filters numbers, non-allowlisted punctuation (including URL/email markers), common sensitive phrases and prompts above 180 characters. It normalizes words, removes conflicting labels and normalized duplicates across splits, then ranks by salted SHA-256. Per intent, it chooses 50 train and 20 calibration rows from upstream train and 24 holdout rows from upstream test. Totals: 200 train, 80 calibration and 96 holdout. Fitting and calibration do not use holdout labels.

Compare deterministic keywords, fixed multinomial naïve Bayes, a per-label calibrated shortcut using the existing constrained router, and an ablation accepting any clear keyword proposal. Count abstentions as incorrect. Success means match or beat fixed correctness while strictly reducing local classifier invocations. Latency is observed, not an enforced decision SLO.

## Observed reference result

Checked the full upstream blob digests and ran exact Python source in memory with the four intents parsed from the original CSVs. Four tests passed. Timings use 2,976 local decisions per policy and exclude CSV I/O, tokenization and fitting.

| Policy | Correct / 96 | Abstentions | Local classifier calls | p50 / p95 / p99 µs |
| --- | ---: | ---: | ---: | ---: |
| deterministic | 61 | 35 | 0 | 1.772 / 2.511 / 3.164 |
| fixed | 96 | 0 | 96 | 3.96 / 7.591 / 20.77 |
| adaptive | 96 | 0 | 35 | 5.2 / 10.916 / 35.194 |
| uncalibrated_ablation | 96 | 0 | 35 | 2.206 / 8.358 / 26.743 |

Adaptive matched fixed correctness and reduced local calls by 61/96 (63.5%). **The uncalibrated ablation matched both metrics and had lower observed p50 and p95 than adaptive.** Calibration provided no observed benefit here, and adaptive was slower than fixed at p50/p95/p99. All 96 paired adaptive/fixed results tied, so the descriptive paired bootstrap interval collapses to 0 points and offers no guarantee on new inputs. A separable and balanced closed set cannot establish open-set robustness, production suitability or provider savings. The next benchmark should sample confusable intents and unknown inputs under a separately frozen protocol. No provider calls or production data were used.
