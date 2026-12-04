"""Offline, versioned routing experiment; not an LLM/provider benchmark."""
import hashlib
import json
import math
import random
import re
import statistics
import time
from collections import Counter
from pathlib import Path

from intelligence.routing import Candidate, route


DATA = Path(__file__).with_name("routing_holdout_v1.json")
DIGEST = "05419c5b31c54fd84c207a530d6b6b39385013c46b8f5bba7d457ac5fcbe3c5c"
LABELS = ("commercial", "finance", "reliability", "research")
SPLITS = {"train": 5, "calibration": 4, "holdout": 5}  # rows/category
TOKENS = {
    "commercial": {"outreach", "pipeline", "prospect", "proposal", "sales", "partner"},
    "finance": {"accounts", "billing", "expense", "invoice", "ledger", "payment", "receivables", "reconcile"},
    "reliability": {"alerts", "deployment", "outage", "recovery", "release", "retries", "uptime", "worker"},
    "research": {"benchmark", "citation", "evaluation", "experiment", "literature", "papers", "research", "study"},
}


def tokens(text):
    return re.findall(r"[a-z]+", text.lower())


def load_holdout(raw):
    if hashlib.sha256(raw).hexdigest() != DIGEST:
        raise ValueError("routing holdout digest mismatch")
    data = json.loads(raw)
    if (data["dataset"], data["license"]) != ("synthetic-work-intent-v1", "CC0-1.0"):
        raise ValueError("unrecognized benchmark")
    indexed = {split: [] for split in SPLITS}
    ids, normalized = set(), set()
    for row in data["examples"]:
        prompt_key = tuple(tokens(row["prompt"]))
        if (row["id"] in ids or not prompt_key or prompt_key in normalized
                or row["label"] not in LABELS or row["split"] not in SPLITS):
            raise ValueError("invalid row or duplicate across splits")
        ids.add(row["id"])
        normalized.add(prompt_key)
        indexed[row["split"]].append(row)
    for split, n in SPLITS.items():
        if Counter(r["label"] for r in indexed[split]) != dict.fromkeys(LABELS, n):
            raise ValueError("wrong split composition")
    return indexed


def rule(words):
    scores = sorted(((len(set(words) & TOKENS[k]), k) for k in LABELS), reverse=True)
    top, label = scores[0]
    if top == 0 or top == scores[1][0]:
        return None, "uncertain"
    return label, "clear" if top >= 2 else "weak"


def fit(rows):
    counts = {k: Counter() for k in LABELS}
    for row in rows:
        counts[row["label"]].update(tokens(row["prompt"]))
    vocab = set().union(*counts.values())
    sizes = {k: sum(c.values()) + len(vocab) for k, c in counts.items()}

    def predict(words):
        scores = {}
        freq = Counter(w for w in words if w in vocab)
        for key, document in counts.items():
            scores[key] = sum(n * math.log((document[w] + 1) / sizes[key]) for w, n in freq.items())
        ranked = sorted(scores, key=lambda k: (-scores[k], k))
        return None if scores[ranked[0]] == scores[ranked[1]] else ranked[0]

    return predict


def calibrate(rows, model):
    rule_trials = []
    model_trials = []
    for row in rows:
        words = tokens(row["prompt"])
        result, tier = rule(words)
        if tier == "clear":
            rule_trials.append(result == row["label"])
        model_trials.append(model(words) == row["label"])
    return dict(rule_n=len(rule_trials), rule_correct=sum(rule_trials),
                model_n=len(model_trials), model_correct=sum(model_trials))


def predict(strategy, text, model, calibration, budget=1):
    words = tokens(text)
    label, tier = rule(words) if strategy != "fixed_model" else (None, None)
    if strategy == "deterministic":
        return label, 0, "rule"
    if strategy == "fixed_model":
        return (model(words), 1, "model") if budget >= 1 else (None, 0, "abstain")
    if strategy != "adaptive":
        raise ValueError("unknown strategy")
    # Smooth calibration accuracy. Only clear rule votes with enough calibration
    # support can substitute. Unit cost is the count of local model invocations.
    estimate = lambda key: (calibration[key + "_correct"] + 1) / (calibration[key + "_n"] + 2)
    candidates = [Candidate("model", 1, estimate("model"), 0)]
    if tier == "clear" and calibration["rule_n"] >= 3:
        candidates.append(Candidate("rule", 0, estimate("rule"), 0))
    decision = route(candidates, budget=budget, minimum_success=.65)
    if decision is None:
        return None, 0, "abstain"
    if decision.name == "rule":
        return label, 0, "rule"
    return model(words), 1, "model"


def nearest_rank(values, percentile):
    return sorted(values)[math.ceil(percentile * len(values)) - 1]


def paired_interval(left, right):
    """Paired prompt bootstrap, illustrative only for this authored split."""
    diff = [int(a) - int(b) for a, b in zip(left, right, strict=True)]
    rng = random.Random(20261204)
    draws = [statistics.mean(rng.choices(diff, k=len(diff))) for _ in range(2000)]
    return [round(100 * nearest_rank(draws, q), 1) for q in (.025, .975)]


def run(raw, repeats=101):
    if type(repeats) is not int or not 1 <= repeats <= 1001:
        raise ValueError("invalid timing repeat count")
    splits = load_holdout(raw)
    model = fit(splits["train"])
    calibration = calibrate(splits["calibration"], model)
    data = splits["holdout"]
    results, markers = {}, {}
    names = ("deterministic", "fixed_model", "adaptive")
    timings = {n: [] for n in names}
    # Warm then rotate timing order across repetitions. Train/calibration and IO
    # are out of timing; count decisions only in the single logical pass.
    for name in names:
        scored, calls, abstain = [], 0, 0
        by_category = {k: {"correct": 0, "n": 0} for k in LABELS}
        paths = Counter()
        for r in data:
            predicted, calls_i, path = predict(name, r["prompt"], model, calibration)
            success = predicted == r["label"]
            scored.append(success)
            calls += calls_i
            abstain += predicted is None
            paths[path] += 1
            by_category[r["label"]]["correct"] += success
            by_category[r["label"]]["n"] += 1
        markers[name] = scored
        results[name] = dict(correct=sum(scored), n=len(data), model_calls=calls,
                             abstentions=abstain, accuracy=statistics.mean(scored),
                             path_counts=dict(paths), by_category=by_category)
    for i in range(repeats):
        for name in names[i % len(names):] + names[:i % len(names)]:
            for row in data:
                ts = time.perf_counter_ns()
                predict(name, row["prompt"], model, calibration)
                timings[name].append(time.perf_counter_ns() - ts)
    for name in names:
        results[name]["decision_latency_us"] = {
            "p" + str(p): round(nearest_rank(timings[name], p / 100) / 1000, 3)
            for p in (50, 95, 99)
        }
    a, b = results["adaptive"], results["fixed_model"]
    return dict(dataset="synthetic-work-intent-v1", sha256=DIGEST,
                split_sizes={k: len(v) for k, v in splits.items()},
                evidence_scope="authored synthetic, offline local classifier, no provider calls",
                calibration=calibration, strategies=results, timing_decisions_per_strategy=len(data) * repeats,
                target_preserved_accuracy_and_fewer_model_calls=(
                    a["correct"] >= b["correct"] and a["model_calls"] < b["model_calls"]),
                adaptive_accuracy_delta_over_fixed_pct_points=round(100 * (a["accuracy"] - b["accuracy"]), 1),
                paired_bootstrap_95_pct_points=paired_interval(markers["adaptive"], markers["fixed_model"]))


def main():
    print(json.dumps(run(DATA.read_bytes()), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
