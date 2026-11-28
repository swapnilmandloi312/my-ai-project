"""Compare downloads of two approved public npm packages over the same window."""

from datetime import date
import http.client
import json
import re

HOST = "api.npmjs.org"
MAX_BYTES = 32 * 1024
PACKAGE = re.compile(r"(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*", re.ASCII)
DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", re.ASCII)


def _count(package, start, end):
    path = f"/downloads/point/{start}:{end}/{package}"
    connection = http.client.HTTPSConnection(HOST, timeout=6)
    try:
        connection.request(
            "GET", path,
            headers={"Accept": "application/json", "User-Agent": "Swapnil-AI-Labs-Competitive-Intelligence/1.0"},
        )
        response = connection.getresponse()
        if response.status != 200:
            raise ValueError(f"npm download lookup failed (HTTP {response.status})")
        body = response.read(MAX_BYTES + 1)
        if len(body) > MAX_BYTES:
            raise ValueError("npm response exceeds the size limit")
        record = json.loads(body)
    except (OSError, http.client.HTTPException, UnicodeError, json.JSONDecodeError, RecursionError):
        raise ValueError("npm download lookup failed") from None
    finally:
        connection.close()

    if not isinstance(record, dict) or (
        record.get("package"), record.get("start"), record.get("end")
    ) != (package, start, end):
        raise ValueError("npm response does not match the approved package and period")
    value = record.get("downloads")
    if type(value) is not int or value < 0:
        raise ValueError("invalid npm download count")
    return {"package": package, "downloads": value, "source_url": f"https://{HOST}{path}"}


def package_comparison(first_package, second_package, start, end):
    """Return two public download totals and their signed difference."""
    if any(not isinstance(name, str) or len(name) > 214 or not PACKAGE.fullmatch(name)
           for name in (first_package, second_package)) or first_package == second_package:
        raise ValueError("two distinct public npm package names are required")
    if not all(isinstance(day, str) and DAY.fullmatch(day) for day in (start, end)):
        raise ValueError("an ISO date range is required")
    first = date.fromisoformat(start)
    last = date.fromisoformat(end)
    if not 0 <= (last - first).days <= 30:
        raise ValueError("download window must span one to 31 days")

    packages = [_count(name, start, end) for name in (first_package, second_package)]
    return {
        "deliverable_type": "public_npm_download_comparison",
        "source": "npm public registry download API",
        "period": {"start": start, "end": end},
        "packages": packages,
        "first_minus_second_downloads": packages[0]["downloads"] - packages[1]["downloads"],
        "measurement_note": "Download totals include automated and repeated traffic. They do not measure unique users or market share.",
    }
