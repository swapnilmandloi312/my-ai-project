"""Read a bounded World Bank indicator series for market research evidence."""

import http.client
import json
import math
import re
from types import MappingProxyType

HOST = "api.worldbank.org"
MAX_BYTES = 256 * 1024
INDICATORS = MappingProxyType({
    "SP.POP.TOTL": ("Population", "people"),
    "IT.NET.USER.ZS": ("Internet use", "percent of population"),
    "NY.GDP.PCAP.CD": ("GDP per capita", "current USD"),
})


def _fetch_series(path):
    for attempt in range(2):
        connection = http.client.HTTPSConnection(HOST, timeout=8)
        try:
            connection.request(
                "GET", path,
                headers={"Accept": "application/json", "User-Agent": "Swapnil-AI-Labs-Market-Research/1.0"},
            )
            response = connection.getresponse()
            if response.status in (502, 503, 504) and attempt == 0:
                continue
            if response.status != 200:
                raise ValueError(f"World Bank lookup failed (HTTP {response.status})")
            raw = response.read(MAX_BYTES + 1)
            if len(raw) > MAX_BYTES:
                raise ValueError("World Bank response exceeds size limit")
            return json.loads(raw)
        except (TimeoutError, ConnectionError):
            if attempt:
                raise ValueError("World Bank data request failed") from None
        except (OSError, http.client.HTTPException, UnicodeError, json.JSONDecodeError, RecursionError):
            raise ValueError("World Bank data request failed") from None
        finally:
            connection.close()


def market_indicator(country, indicator, start_year, end_year):
    """Fetch a fixed-source series, retaining null observations and source provenance."""
    if not isinstance(country, str) or re.fullmatch(r"[A-Z]{3}", country) is None:
        raise ValueError("a three-letter World Bank country code is required")
    if not isinstance(indicator, str) or indicator not in INDICATORS:
        raise ValueError("market indicator is not supported")
    if (type(start_year) is not int or type(end_year) is not int
            or not 1960 <= start_year <= end_year <= 2100 or end_year - start_year >= 10):
        raise ValueError("market indicator range must span at most ten years")

    path = (
        f"/v2/country/{country}/indicator/{indicator}"
        f"?date={start_year}:{end_year}&format=json&per_page=10&source=2"
    )
    payload = _fetch_series(path)

    if (not isinstance(payload, list) or len(payload) != 2
            or not isinstance(payload[0], dict) or payload[0].get("pages") != 1
            or not isinstance(payload[1], list) or len(payload[1]) > 10):
        raise ValueError("World Bank response did not contain a complete bounded series")

    observations = dict.fromkeys(range(start_year, end_year + 1))
    seen = set()
    for row in payload[1]:
        if not isinstance(row, dict):
            raise ValueError("invalid World Bank observation")
        reference = row.get("indicator")
        date = row.get("date")
        value = row.get("value")
        if (row.get("countryiso3code") != country or not isinstance(reference, dict)
                or reference.get("id") != indicator or not isinstance(date, str)
                or re.fullmatch(r"[0-9]{4}", date) is None):
            raise ValueError("World Bank observation does not match the request")
        year = int(date)
        if year not in observations or year in seen:
            raise ValueError("World Bank response contains an unexpected year")
        if value is not None and (
            type(value) not in (int, float) or not 0 <= value <= 10**16 or not math.isfinite(value)
        ):
            raise ValueError("invalid World Bank indicator value")
        seen.add(year)
        observations[year] = value

    label, unit = INDICATORS[indicator]
    latest = next(
        ({"year": year, "value": observations[year]}
         for year in range(end_year, start_year - 1, -1) if observations[year] is not None),
        None,
    )
    return {
        "deliverable_type": "market_indicator_series",
        "source": "World Bank World Development Indicators",
        "source_url": "https://" + HOST + path,
        "country": country,
        "indicator": indicator,
        "label": label,
        "unit": unit,
        "observations": [{"year": year, "value": value} for year, value in observations.items()],
        "latest_observed": latest,
    }


def indicator_quality(country, indicator, start_year, end_year):
    """Audit availability and indicator-specific value constraints for the requested series."""
    series = market_indicator(country, indicator, start_year, end_year)
    missing = []
    invalid = []
    observed = 0
    for observation in series["observations"]:
        year, value = observation["year"], observation["value"]
        if value is None:
            missing.append(year)
            continue
        observed += 1
        if (indicator == "SP.POP.TOTL" and value % 1 != 0
                or indicator == "IT.NET.USER.ZS" and value > 100):
            invalid.append(year)

    return {
        "deliverable_type": "world_bank_series_quality_audit",
        "source": series["source"],
        "source_url": series["source_url"],
        "country": country,
        "indicator": indicator,
        "unit": series["unit"],
        "period": {"start_year": start_year, "end_year": end_year},
        "expected_observations": end_year - start_year + 1,
        "observed": observed,
        "missing_years": missing,
        "invalid_value_years": invalid,
        "quality_status": "review_required" if missing or invalid else "checks_passed",
    }
