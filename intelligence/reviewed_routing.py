"""Offline CEO assignment experiment. Host-supplied memory holds review decisions.

Returns a department recommendation only. A host must separately authorize any
subsequent assignment or execution. No external identity or storage integration.
"""
import hashlib
import json
from functools import lru_cache
from pathlib import Path

from intelligence import routing, routing_holdout as experiment

VERSION = "ceo-department-routing-v1"
PURPOSE = "recommend_department"
REVIEW_KEY = "review:" + VERSION


def _digest(value):
    return hashlib.sha256(value).hexdigest()


@lru_cache(maxsize=1)
def _evaluation_record():
    """Measure the installed revision once per process and keep immutable evidence."""
    raw = experiment.DATA.read_bytes()
    result = experiment.run(raw, repeats=1)
    fixed = result["strategies"]["fixed_model"]
    adaptive = result["strategies"]["adaptive"]
    eligible = (
        result["target_preserved_accuracy_and_fewer_model_calls"]
        and all(adaptive["by_category"][category]["correct"] >= scores["correct"]
                for category, scores in fixed["by_category"].items())
    )
    evidence = {
        "version": VERSION,
        "scope": "offline synthetic routing",
        "holdout_sha256": result["sha256"],
        "implementation_sha256": {
            name: _digest(Path(path).read_bytes())
            for name, path in (("experiment", experiment.__file__),
                               ("routing", routing.__file__), ("gate", __file__))
        },
        "eligible": eligible,
        "holdout_cases": fixed["n"],
        "champion": [fixed["correct"], fixed["model_calls"]],
        "challenger": [adaptive["correct"], adaptive["model_calls"]],
        "by_category": {category: [scores["correct"], adaptive["by_category"][category]["correct"]]
                        for category, scores in fixed["by_category"].items()},
        "paired_interval_pct_points": result["paired_bootstrap_95_pct_points"],
    }
    canonical = json.dumps(evidence, sort_keys=True, separators=(",", ":")).encode()
    return json.dumps({**evidence, "evaluation_id": _digest(canonical)}, sort_keys=True)


def evaluate():
    """Return a fresh copy of the measured evidence for the running process."""
    return json.loads(_evaluation_record())


def recommend(memory, workspace, task, *, authorized, now):
    """Read a time-bound decision entered by the trusted host after review."""
    if authorized is not True:
        raise PermissionError("host authorization required")
    evaluation = evaluate()
    strategy = "fixed_model"
    record = memory.get(workspace, REVIEW_KEY, now=now)
    if record and record["source"] == "user_confirmed" and evaluation["eligible"]:
        try:
            decision = json.loads(record["value"])
        except ValueError:
            decision = None
        if (
            isinstance(decision, dict) and decision.get("decision") == "approved"
            and decision.get("workspace") == workspace and decision.get("purpose") == PURPOSE
            and decision.get("evaluation_id") == evaluation["evaluation_id"]
            and all(isinstance(decision.get(k), str) and decision[k].strip()
                    for k in ("author", "reviewer"))
            and decision["author"].strip().casefold() != decision["reviewer"].strip().casefold()
        ):
            strategy = "adaptive"

    splits = experiment.load_holdout(experiment.DATA.read_bytes())
    classifier = experiment.fit(splits["train"])
    calibration = experiment.calibrate(splits["calibration"], classifier)
    department, calls, _ = experiment.predict(strategy, task, classifier, calibration)
    return {"department": department, "classifier_calls": calls, "strategy": strategy,
            "evaluation_id": evaluation["evaluation_id"]}
