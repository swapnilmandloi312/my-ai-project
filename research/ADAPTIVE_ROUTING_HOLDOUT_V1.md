# Adaptive Intelligence Engine: synthetic routing holdout v1

Evaluate one narrow question: can a calibrated rule shortcut preserve accuracy and reduce local classifier invocations on a fixed task-routing split? This is a synthetic engineering benchmark, not production evidence, an LLM comparison, or a novelty claim.

## Reproduce

From the repository root with Python 3.12 or later and no additional dependencies:

```bash
python3 -m unittest -v intelligence.test_routing_holdout
python3 -m intelligence.routing_holdout
```

The original authored prompts in `routing_holdout_v1.json` are dedicated under CC0-1.0. No customer prompts, production records, model weights, or external datasets are included. The input byte checksum is `05419c5b31c54fd84c207a530d6b6b39385013c46b8f5bba7d457ac5fcbe3c5c`. The dataset assigns 20 training, 16 calibration, and 20 holdout prompts across four equally represented intent labels. Split and prompt deduplication are checked. The fixed multinomial naïve Bayes classifier trains only on the training split. The adaptive policy uses calibration labels to estimate rule and classifier success, then reuses `intelligence.routing.route` to choose the minimum-cost admissible option. It does not use holdout labels for decisions.

Policies: a keyword vote with abstention on absent or tied evidence; a fixed local classifier; and an adaptive policy which admits a clear rule only with sufficient calibration support and confidence, else uses the local classifier or abstains. Abstentions count as misses. Success criterion: adaptive correct count must be no lower than fixed while strictly reducing model invocations. Either condition failing falsifies that criterion on this split.

## Observed reference run

Python 3.12.16, exact benchmark/fixture/upstream router loaded into memory because the local checkout was read-only. Five tests passed. On another machine, scores and invocation counts should match; timing can vary.

| Policy | Correct / 20 | Abstentions | Local model calls | Decision p50 / p95 / p99 (µs) |
| --- | ---: | ---: | ---: | ---: |
| deterministic | 11 | 9 | 0 | 3.26 / 4.277 / 18.999 |
| fixed_model | 12 | 0 | 20 | 7.265 / 11.177 / 63.48 |
| adaptive | 13 | 0 | 14 | 10.8 / 15.19 / 55.219 |

Adaptive used six rule calls and 14 local classifier invocations, versus 20 classifier calls for fixed. The +5 percentage point paired accuracy difference has an illustrative prompt-resampling interval of 0 to +15 points; it does not establish generalization. Adaptive had slower median and p95 local decision latency than fixed in this run despite invoking the classifier less often. Timings use 2,020 repeated local decisions per policy and exclude fitting, file I/O and setup; this is not a system load test. The invocation count is a compute proxy, not a provider price or energy measure. No provider calls were made.

The fixture is small, English-only, authored by the same implementer as the policy, and not independently blinded. Stronger baselines and independently drawn/licensed examples are needed before production or commercial claims. [RouteLLM](https://arxiv.org/abs/2406.18665) is prior art for learned quality–cost routing between LLMs; this fixture neither reimplements nor directly compares with it.
