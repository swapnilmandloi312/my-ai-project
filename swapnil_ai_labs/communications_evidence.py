"""Read bounded communications evidence from the approved public GitHub repository."""

from datetime import datetime, timezone
import http.client
import json
import os

from swapnil_ai_labs.public_github_evidence import MAX_RESPONSE, REPOSITORY, public_revision_deliverable


COMMUNICATIONS_CATEGORIES = frozenset({
    "content_strategy", "developer_relations", "marketing_analytics", "video_production",
})

REPOSITORY_URL = f"https://github.com/{REPOSITORY}"


def _distribution_metrics():
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "Swapnil-AI-Labs-Communications-Evidence",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = os.environ.get("SAL_GITHUB_READ_TOKEN")
    if token:
        headers["Authorization"] = "Bearer " + token
    connection = http.client.HTTPSConnection("api.github.com", timeout=5)
    try:
        connection.request("GET", f"/repos/{REPOSITORY}", headers=headers)
        response = connection.getresponse()
        if response.status != 200:
            raise ValueError(f"repository metrics unavailable (HTTP {response.status})")
        raw = response.read(MAX_RESPONSE + 1)
        if len(raw) > MAX_RESPONSE:
            raise ValueError("repository metrics response exceeds limit")
        data = json.loads(raw)
    except (OSError, http.client.HTTPException, UnicodeError, json.JSONDecodeError, RecursionError):
        raise ValueError("repository metrics request failed") from None
    finally:
        connection.close()
    if not isinstance(data, dict) or data.get("full_name") != REPOSITORY or data.get("private") is not False:
        raise ValueError("unexpected public repository")
    counters = {"stars": data.get("stargazers_count"), "forks": data.get("forks_count")}
    if any(type(value) is not int or value < 0 for value in counters.values()):
        raise ValueError("repository engagement counters missing")
    return {
        "source_url": REPOSITORY_URL,
        "observed_at": datetime.now(timezone.utc).isoformat(),
        "repository_engagement": counters,
    }


def communications_deliverable(category, revision):
    """Build a category-specific handoff from one approved immutable commit."""
    if category not in COMMUNICATIONS_CATEGORIES:
        raise ValueError("category is outside communications scope")
    change = public_revision_deliverable("engineering", revision)
    common = {
        "repository": REPOSITORY, "source_revision": revision,
        "revision_url": change["source_url"], "paths_truncated": change["paths_truncated"],
    }
    paths = change["changed_paths"]
    if category == "content_strategy":
        evidence = [path for path in paths if (path.startswith(("docs/", "distribution/", "research/"))
                        and path.lower().endswith((".md", ".rst"))) or path == "README.md"]
        return {**common,
                "deliverable_type": "source_backed_editorial_brief",
                "story_angle": "Explain the documented change and how to reproduce it"
                if evidence else "Gather source documentation and a reproducible example before drafting",
                "source_documents": evidence,
                "editorial_gate": "Verify behavior and evidence before using external claims"}
    if category == "developer_relations":
        examples = [path for path in paths if path.startswith(("examples/", "integrations/"))
                    or path.rsplit("/", 1)[-1].startswith(("demo", "quickstart"))]
        documentation = [path for path in paths if path.lower().endswith((".md", ".rst"))]
        return {**common,
                "deliverable_type": "developer_enablement_handoff",
                "changed_examples": examples,
                "changed_documentation": documentation,
                "handoff_check": "Reproduce changed examples with clean environment and document expected output"}
    if category == "video_production":
        demo_paths = [path for path in paths if path.startswith(("examples/", "integrations/", "website/"))
                      or path.rsplit("/", 1)[-1].startswith(("demo", "quickstart"))]
        shots = [{"shot": "Show changed surface and reproduction", "sources": demo_paths[:6]}] if demo_paths else []
        shots.append({"shot": "Show exact revision", "sources": [change["source_url"]]})
        return {**common,
                "deliverable_type": "revision_demo_shot_list",
                "demo_sources": demo_paths,
                "shots": shots,
                "capture_gate": "Check the demo runs and obtain rights for any recorded material before filming"}
    return {**common, **_distribution_metrics(),
            "deliverable_type": "repository_distribution_measurement",
            "attribution": "Unavailable from aggregate repository counters",
            "measurement_plan": "Compare the same counters over time and instrument consented campaign links separately"}
