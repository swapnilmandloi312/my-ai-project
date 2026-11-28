"""Offline scoping, onboarding and quote estimates for the research pilot."""

import argparse
import json
from dataclasses import dataclass
from types import MappingProxyType


@dataclass(frozen=True)
class Package:
    name: str
    minimum_price: int
    maximum_price: int
    maximum_tools: int
    deliverables: tuple[str, ...]
    acceptance: tuple[str, ...]


PACKAGES = MappingProxyType({
    "boundary-review": Package(
        "Agent tool boundary review", 750, 1500, 2,
        ("Tool and data-flow inventory", "Authorization gaps ranked by impact", "Remediation backlog"),
        ("Every scoped tool has an owner and documented caller", "Each gap links to reproducible evidence"),
    ),
    "read-only-pilot": Package(
        "Read-only agent reliability pilot", 1500, 3000, 1,
        ("Scoped read-only integration", "Baseline and replay results", "Owner handover and rollback notes"),
        ("Compare authorized completion and disallowed execution separately",
         "Reproduce failed and successful cases from approved evidence", "Demonstrate rollback in isolation"),
    ),
    "evaluation-pack": Package(
        "Agent evaluation package", 1000, 2500, 2,
        ("Versioned evaluation cases", "Baseline and candidate scorecard", "Failure analysis and reproduction guide"),
        ("Apply the same cases to the baseline and candidate", "Link reported metrics to versioned raw results"),
    ),
})

DATA_MODES = frozenset({"synthetic", "approved-non-sensitive"})

ONBOARDING = (
    "Confirm the technical owner, tenant boundary and read-only tool scope.",
    "Get written approval for the data, evaluation cases and allowed environments.",
    "Agree on the baseline, acceptance metrics and failure conditions.",
    "Run the baseline in isolation and attach approved evidence.",
    "Review results, rollback, handover and publication permissions.",
)


def estimate(package_id, *, tool_count, approved_data_mode, hours, cost_per_hour, price):
    """Return an internal engagement estimate in whole USD."""
    if package_id not in PACKAGES:
        raise ValueError("unknown package")
    package = PACKAGES[package_id]
    if type(tool_count) is not int or not 1 <= tool_count <= package.maximum_tools:
        raise ValueError(f"scope requires 1 to {package.maximum_tools} tools")
    if approved_data_mode not in DATA_MODES:
        raise ValueError("synthetic or explicitly approved non-sensitive data required")
    if type(hours) is not int or hours < 1 or type(cost_per_hour) is not int or cost_per_hour < 0:
        raise ValueError("hours and internal cost must be whole, nonnegative inputs with at least one hour")
    if type(price) is not int or not package.minimum_price <= price <= package.maximum_price:
        raise ValueError("price falls outside the internal package range")

    modeled_labor_cost = hours * cost_per_hour
    return {
        "package": package.name,
        "currency": "USD",
        "status": "internal_estimate",
        "scope": {"tool_count": tool_count, "data_mode": approved_data_mode, "access": "read_only"},
        "deliverables": package.deliverables,
        "acceptance": package.acceptance,
        "onboarding": ONBOARDING,
        "price_range": [package.minimum_price, package.maximum_price],
        "proposed_price": price,
        "modeled_labor_cost": modeled_labor_cost,
        "contribution_before_nonlabor_costs": price - modeled_labor_cost,
        "needs_pricing_review": modeled_labor_cost >= price,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", choices=PACKAGES)
    parser.add_argument("--tools", type=int, required=True)
    parser.add_argument("--data", choices=sorted(DATA_MODES), required=True)
    parser.add_argument("--hours", type=int, required=True)
    parser.add_argument("--cost-per-hour", type=int, required=True)
    parser.add_argument("--price", type=int, required=True)
    args = parser.parse_args()
    try:
        result = estimate(
            args.package, tool_count=args.tools, approved_data_mode=args.data, hours=args.hours,
            cost_per_hour=args.cost_per_hour, price=args.price,
        )
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
