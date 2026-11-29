"""Offline policy contract. Never grants production authority or executes tools."""
from dataclasses import dataclass
from swapnil_ai_labs.forty_profiles import PROFILES

@dataclass(frozen=True)
class Policy:
    workspace: str
    category: str
    tool: str
    data_scope: str
    max_runs: int
    min_interval_seconds: int
    max_runtime_seconds: int

def eligible(policy, *, workspace, category, tool, data_scope, stopped,
             paused, runs, elapsed_seconds, requested_seconds, cost_micros,
             risk, operation):
    """Advisory only: trusted runtime must independently enforce all gates atomically."""
    if type(policy) is not Policy or stopped is not False or paused is not False:
        return False
    if not all(type(x) is str and x for x in
            (workspace, category, tool, data_scope, risk, operation,
             policy.workspace, policy.category, policy.tool, policy.data_scope)):
        return False
    if category not in PROFILES:
        return False
    if (workspace, category, tool, data_scope) != (
            policy.workspace, policy.category, policy.tool, policy.data_scope):
        return False
    if risk != "low" or operation != "read_only":
        return False
    numbers = (runs, elapsed_seconds, requested_seconds, cost_micros,
               policy.max_runs, policy.min_interval_seconds, policy.max_runtime_seconds)
    if any(type(n) is not int or n < 0 for n in numbers):
        return False
    return (cost_micros == 0 and 0 <= runs < policy.max_runs <= 24
            and elapsed_seconds >= policy.min_interval_seconds >= 3600
            and 0 < requested_seconds <= policy.max_runtime_seconds <= 120)
