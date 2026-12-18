"""Internal USD model. No quotes or capacity reservations."""
from math import ceil

def model(hours, loaded_rate, direct_costs, fee, target_percent=50):
    if any(type(v) is not int or v < 0 for v in
           (hours, loaded_rate, direct_costs, fee, target_percent)):
        raise ValueError("Expected nonnegative whole inputs")
    if not hours or not loaded_rate or target_percent >= 100:
        raise ValueError("Check hours, hourly rate and margin target")
    cost = hours * loaded_rate + direct_costs
    return dict(mode="estimate", direct_cost=cost, gross_profit=fee-cost,
                margin_percent=100*(fee-cost)/fee if fee else None,
                minimum_fee=ceil(cost*100/(100-target_percent)))
