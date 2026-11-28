"""Generate or verify a local review bundle for the bounded retrieval benchmark."""

import argparse
import hashlib
import json
import os
import random
import re
from pathlib import Path

from intelligence.context import select

SEED = 4107
BUDGETS = (6, 12, 24)
SCENARIOS = ("exact", "paraphrased", "oversized")
CASES_PER_SCENARIO = 24
METHODS = ("source_order", "term_overlap", "bm25")
SCOPE = "Authored synthetic retrieval cases with whitespace word budgets. No model or customer data."


def _sample(case, scenario, rng):
    target = {"id": f"{case}-target", "text": "orchid contract review findings"}
    query = "orchid contract review"
    if scenario == "paraphrased":
        target["text"] = "orchid agreement audit findings"
    elif scenario == "oversized":
        target["text"] += " " + " ".join(["background"] * 30)
    rows = [
        target,
        {"id": f"{case}-service", "text": "service contract review checklist"},
        {"id": f"{case}-update", "text": "orchid schedule status change"},
        {"id": f"{case}-award", "text": "award contract monthly update"},
        {"id": f"{case}-test", "text": "integration testing report"},
        {"id": f"{case}-notes", "text": "release notes team update"},
    ]
    rng.shuffle(rows)
    return target["id"], query, rows


def _prefix_fit(rows, budget):
    selected = []
    for row in rows:
        size = len(row["text"].split())
        if size <= budget:
            selected.append(row)
            budget -= size
    return selected


def benchmark():
    rng = random.Random(SEED)
    results = []
    for scenario in SCENARIOS:
        for number in range(CASES_PER_SCENARIO):
            case = f"{scenario}-{number:02d}"
            expected, query, rows = _sample(case, scenario, rng)
            terms = set(query.split())
            overlap = sorted(rows, key=lambda row: -len(terms.intersection(row["text"].split())))
            for budget in BUDGETS:
                choices = {
                    "source_order": _prefix_fit(rows, budget),
                    "term_overlap": _prefix_fit(overlap, budget),
                    "bm25": select(query, rows, word_budget=budget),
                }
                for method, selected in choices.items():
                    words = sum(len(row["text"].split()) for row in selected)
                    if words > budget:
                        raise ValueError("retrieval result exceeded the word budget")
                    ids = [row["id"] for row in selected]
                    results.append({
                        "case": case, "scenario": scenario, "budget": budget, "method": method,
                        "expected": expected, "selected": ids, "words": words,
                        "target_hit": expected in ids,
                    })
    return results


def _summary(rows):
    counts = {}
    for row in rows:
        key = (row["scenario"], row["budget"], row["method"])
        bucket = counts.setdefault(key, {"cases": 0, "hits": 0, "words": 0})
        bucket["cases"] += 1
        bucket["hits"] += int(row["target_hit"])
        bucket["words"] += row["words"]
    return [
        {"scenario": scenario, "budget": budget, "method": method, **counts[(scenario, budget, method)]}
        for scenario in SCENARIOS for budget in BUDGETS for method in METHODS
    ]


def _json(data):
    return (json.dumps(data, sort_keys=True, separators=(",", ":")) + "\n").encode()


def review_files(revision):
    if not isinstance(revision, str) or not re.fullmatch(r"(?:[a-f0-9]{40}|[a-f0-9]{64})", revision):
        raise ValueError("provide a full lowercase Git commit ID for the source")
    rows = benchmark()
    breakdown = _summary(rows)
    lines = [
        "# Retrieval benchmark for private review",
        "", SCOPE, "", f"Source commit: `{revision}`", "",
        "| Scenario | Word budget | Method | Target hits | Total words |",
        "| --- | ---: | --- | ---: | ---: |",
    ]
    for item in breakdown:
        lines.append(
            f"| {item['scenario']} | {item['budget']} | {item['method']} | "
            f"{item['hits']}/{item['cases']} | {item['words']} |"
        )
    lines.extend([
        "", "All methods receive identical documents and the same word budget. "
        "The oversized target deliberately cannot fit. The paraphrased condition measures the "
        "effect of terminology mismatch. This benchmark uses authored cases and does not "
        "estimate generalization, latency, or human relevance.", "",
    ])
    files = {
        "results.jsonl": b"".join(_json(row) for row in rows),
        "summary.json": _json(breakdown),
        "REVIEW.md": "\n".join(lines).encode(),
    }
    files["manifest.json"] = _json({
        "schema": 1, "seed": SEED, "source_revision": revision, "scope": SCOPE,
        "files": {name: hashlib.sha256(contents).hexdigest() for name, contents in files.items()},
    })
    return files


def write_review(path, revision):
    files = review_files(revision)
    path.mkdir(mode=0o700)
    for name, contents in files.items():
        with os.fdopen(os.open(path / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as stream:
            stream.write(contents)


def verify_review(path, revision):
    files = review_files(revision)
    if {item.name for item in path.iterdir()} != set(files):
        raise ValueError("unexpected bundle contents")
    for name, contents in files.items():
        item = path / name
        if item.is_symlink() or not item.is_file():
            raise ValueError(f"invalid bundle file: {name}")
        with item.open("rb") as stream:
            if stream.read(len(contents) + 1) != contents:
                raise ValueError(f"bundle differs from reproduction: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("build", "verify"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--revision", required=True)
    args = parser.parse_args()
    try:
        if args.command == "build":
            write_review(args.directory, args.revision)
        else:
            verify_review(args.directory, args.revision)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(f"Review bundle {args.command} complete")


if __name__ == "__main__":
    main()
