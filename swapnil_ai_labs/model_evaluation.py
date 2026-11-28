"""Evaluate bounded forecasting models on a real World Bank temporal holdout."""

import hashlib
import json
from statistics import fmean, linear_regression

from swapnil_ai_labs.world_bank_evidence import market_indicator


def evaluate_forecast(country, indicator, start_year, end_year):
    """Compare last-value persistence and fitted linear trend on three unseen years."""
    if (type(start_year) is not int or type(end_year) is not int
            or not 1960 <= start_year <= end_year <= 2100 or not 7 <= end_year - start_year <= 9):
        raise ValueError("model evaluation needs eight to ten consecutive years")
    series = market_indicator(country, indicator, start_year, end_year)
    observations = series["observations"]
    if any(row["value"] is None for row in observations):
        raise ValueError("model evaluation requires a complete source series")
    if (indicator == "IT.NET.USER.ZS" and any(row["value"] > 100 for row in observations)
            or indicator == "SP.POP.TOTL" and any(row["value"] % 1 for row in observations)):
        raise ValueError("model evaluation source values violate the indicator domain")

    training = observations[:-3]
    holdout = observations[-3:]
    years = [row["year"] - start_year for row in training]
    values = [row["value"] for row in training]
    trend = linear_regression(years, values)
    rows = [{
        "year": row["year"],
        "actual": row["value"],
        "persistence": values[-1],
        "linear_trend": trend.intercept + trend.slope * (row["year"] - start_year),
    } for row in holdout]
    scores = {
        method: {
            "mean_absolute_error": fmean(abs(row[method] - row["actual"]) for row in rows),
            "max_absolute_error": max(abs(row[method] - row["actual"]) for row in rows),
        }
        for method in ("persistence", "linear_trend")
    }
    winner = min(scores, key=lambda method: scores[method]["mean_absolute_error"])
    dataset = json.dumps(observations, separators=(",", ":"), sort_keys=True, allow_nan=False)
    return {
        "deliverable_type": "temporal_forecast_model_evaluation",
        "source": series["source"],
        "source_url": series["source_url"],
        "country": country,
        "indicator": indicator,
        "unit": series["unit"],
        "training": training,
        "holdout": rows,
        "dataset_sha256": hashlib.sha256(dataset.encode()).hexdigest(),
        "linear_trend_per_year": trend.slope,
        "scores": scores,
        "lowest_holdout_mae": winner,
        "selection_rule": "Lowest mean absolute error on three held-out years; ties favor persistence.",
        "scope": "One historical series and one fixed holdout; results may change when the source revises data.",
    }
