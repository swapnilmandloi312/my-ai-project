"""Closed-set BANKING77 routing benchmark. Local only; no provider clients."""
import argparse
import csv
import hashlib
import io
import json
import math
import random
import re
import time
from collections import Counter
from pathlib import Path

from intelligence.routing import Candidate, route

SOURCE = "57ec275d8078af65b7731c2a98be812d844a6d6b"
BLOBS = ("98e2543cf482d0dca7bfb175ebe35d98efad95be", "799687a8367359432985b8b13d85a2baf73f92dd")
LABELS = ("card_arrival", "pending_transfer", "declined_cash_withdrawal", "card_payment_wrong_exchange_rate")
POLICIES = ("deterministic", "fixed", "adaptive", "uncalibrated_ablation")
KEYS = {
    "card_arrival": ("card", "arrive", "arrived", "delivery", "delivered", "receive", "received", "shipping"),
    "pending_transfer": ("transfer", "transfers", "pending", "processing", "recipient", "complete"),
    "declined_cash_withdrawal": ("withdrawal", "withdraw", "atm", "cash", "declined", "failed", "rejected"),
    "card_payment_wrong_exchange_rate": ("exchange", "rate", "currency", "conversion", "converted", "foreign", "payment"),
}
CLEAN = re.compile(r"[A-Za-z ',.’!?\-]{1,180}")
EXCLUDE = re.compile(r"\b(?:password|pin|passport|social security|street address|phone number|account number|email address|threat|bomb|kill)\b", re.I)


def words(text):
    return tuple(re.findall(r"[a-z]+", text.lower()))


def git_blob(raw):
    return hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest()


def read_source(raw, expected):
    if git_blob(raw) != expected:
        raise ValueError("input does not match pinned upstream Git blob")
    reader = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""))
    if next(reader) != ["text", "category"]:
        raise ValueError("unexpected upstream columns")
    return list(reader)


def split_rows(train, test):
    """Stratified fixed quotas from upstream splits; no holdout lookup in fitting."""
    out = {"train": [], "calibration": [], "holdout": []}
    keep = set(LABELS)
    grouped = {}
    for dataset, rows in (("train", train), ("holdout", test)):
        grouped[dataset] = {}
        for text, label in rows:
            if label not in keep or not CLEAN.fullmatch(text) or EXCLUDE.search(text):
                continue
            key = words(text)
            if len(key) >= 3:
                grouped[dataset].setdefault(key, set()).add(label)
    # Discard conflicting labels and any holdout prompt whose normalized text appeared upstream train.
    for label in LABELS:
        for name, al in (("train", 70), ("holdout", 24)):
            pool = [k for k, choices in grouped[name].items() if choices == {label}
                    and (name != "holdout" or k not in grouped["train"])]
            pool.sort(key=lambda k: hashlib.sha256(("v1|" + " ".join(k)).encode()).digest())
            if len(pool) < al:
                raise ValueError(f"insufficient redacted unique samples for {label} {name}")
            if name == "train":
                out["train"] += [(p, label) for p in pool[:50]]
                out["calibration"] += [(p, label) for p in pool[50:70]]
            else:
                out[name] += [(p, label) for p in pool[:al]]
    return out


def rule(tokens):
    vocabulary = set(tokens)
    ranks = sorted(((len(vocabulary.intersection(KEYS[k])), k) for k in LABELS), reverse=True)
    if ranks[0][0] < 2 or ranks[0][0] == ranks[1][0]:
        return None
    return ranks[0][1]


def fit(rows):
    counts = {name: Counter() for name in LABELS}
    for tokens, label in rows:
        counts[label].update(tokens)
    vocabulary = set().union(*counts.values())
    lprob = {}
    for key in LABELS:
        den = sum(counts[key].values()) + len(vocabulary)
        lprob[key] = {w: math.log((counts[key][w] + 1) / den) for w in vocabulary}

    def model(tokens):
        scores = sorted(((sum(lprob[key].get(w, 0.) for w in tokens), key) for key in LABELS), reverse=True)
        return None if scores[0][0] == scores[1][0] else scores[0][1]
    return model


def calibrate(rows, model):
    stats = {key: [0, 0] for key in ("fixed", *LABELS)}
    for tokens, label in rows:
        proposal = rule(tokens)
        for key, chosen in (("fixed", model(tokens)), (proposal, proposal)):
            if key is not None:
                stats[key][0] += int(chosen == label)
                stats[key][1] += 1
    return stats


def infer(policy, tokens, model, stats):
    if policy == "fixed":
        return model(tokens), 1
    pick = rule(tokens)
    if policy == "deterministic":
        return pick, 0
    if policy == "uncalibrated_ablation":
        return (pick, 0) if pick is not None else (model(tokens), 1)
    if policy != "adaptive":
        raise ValueError("unknown strategy")
    def candidate(name, cost, bucket):
        correct, n = stats[bucket]
        return Candidate(name, cost, (correct + 1) / (n + 2), 0)
    options = [candidate("model", 1, "fixed")]
    if pick is not None and stats[pick][1] >= 6:
        options.append(candidate("rule", 0, pick))
    decision = route(options, budget=1, minimum_success=.80)
    if decision is None:
        return None, 0
    return (pick, 0) if decision.name == "rule" else (model(tokens), 1)


def q(values, frac):
    return sorted(values)[math.ceil(frac * len(values)) - 1]


def run(splits, repeats=31):
    if type(repeats) is not int or not 1 <= repeats <= 101:
        raise ValueError("timing repeats must be 1–101")
    model = fit(splits["train"])
    stats = calibrate(splits["calibration"], model)
    holdout = splits["holdout"]
    summary, timings, marks = {}, {k: [] for k in POLICIES}, {}
    for name in POLICIES:
        tags = {label: [0, 0] for label in LABELS}
        observed = [infer(name, tokens, model, stats) for tokens, label in holdout]
        marks[name] = [int(guess == label) for (guess, _), (_, label) in zip(observed, holdout, strict=True)]
        for flag, (_, label) in zip(marks[name], holdout, strict=True):
            tags[label][0] += flag
            tags[label][1] += 1
        summary[name] = {"correct": sum(marks[name]), "n": len(holdout),
                         "abstentions": sum(g is None for g, _ in observed),
                         "calls": sum(c for _, c in observed), "categories_correct_and_n": tags}
    for i in range(repeats):
        for name in POLICIES[i % len(POLICIES):] + POLICIES[:i % len(POLICIES)]:
            for tokens, _ in holdout:
                start = time.perf_counter_ns()
                infer(name, tokens, model, stats)
                timings[name].append(time.perf_counter_ns() - start)
    for name in POLICIES:
        summary[name]["decision_latency_us"] = [round(q(timings[name], p) / 1000, 3) for p in (.5, .95, .99)]
    pairs = [x - y for x, y in zip(marks["adaptive"], marks["fixed"], strict=True)]
    rng = random.Random(20261204)
    dist = [100 * sum(rng.choices(pairs, k=len(pairs))) / len(pairs) for _ in range(2000)]
    adaptive, fixed = summary["adaptive"], summary["fixed"]
    return {
        "source": SOURCE, "filter": "closed-set-safe-subset-v1", "counts": {k: len(v) for k, v in splits.items()},
        "calibration_correct_and_n": stats, "strategies": summary, "timings_per_strategy": repeats * len(holdout),
        "accuracy_delta_vs_fixed_95pct_interval_pp": [round(q(dist, p), 2) for p in (.025, .975)],
        "preserved_accuracy_and_used_fewer_calls": adaptive["correct"] >= fixed["correct"] and adaptive["calls"] < fixed["calls"],
        "evidence_scope": "CC-BY-4.0 textual benchmark, local CPU, no provider or production traffic",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("train", type=Path)
    parser.add_argument("test", type=Path)
    args = parser.parse_args()
    splits = split_rows(read_source(args.train.read_bytes(), BLOBS[0]), read_source(args.test.read_bytes(), BLOBS[1]))
    print(json.dumps(run(splits), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
