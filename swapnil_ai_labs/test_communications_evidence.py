import json
import unittest
from unittest.mock import patch

from swapnil_ai_labs.communications_evidence import (
    COMMUNICATIONS_CATEGORIES, REPOSITORY, communications_deliverable,
)


REVISION = "a" * 40


class CommunicationsTests(unittest.TestCase):
    @patch("swapnil_ai_labs.communications_evidence.http.client.HTTPSConnection")
    @patch("swapnil_ai_labs.communications_evidence.public_revision_deliverable")
    def test_distinct_category_deliverables_from_common_source(self, commit, https):
        commit.return_value = {
            "source_url": f"https://github.com/{REPOSITORY}/commit/{REVISION}",
            "paths_truncated": False,
            "changed_paths": ["docs/report.md", "examples/demo.py", "website/index.html"],
        }
        response = https.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = json.dumps({
            "full_name": REPOSITORY, "private": False, "stargazers_count": 2, "forks_count": 1,
        }).encode()
        deliverables = {category: communications_deliverable(category, REVISION)
                        for category in COMMUNICATIONS_CATEGORIES}
        self.assertEqual(len({row["deliverable_type"] for row in deliverables.values()}), 4)
        self.assertTrue(all(row["source_revision"] == REVISION for row in deliverables.values()))
        self.assertEqual(deliverables["content_strategy"]["source_documents"], ["docs/report.md"])
        self.assertEqual(deliverables["developer_relations"]["changed_examples"], ["examples/demo.py"])
        self.assertEqual(deliverables["marketing_analytics"]["repository_engagement"], {"stars": 2, "forks": 1})
        self.assertEqual(len(deliverables["video_production"]["shots"]), 2)
        https.assert_called_once_with("api.github.com", timeout=5)
        request = https.return_value.request.call_args
        self.assertEqual(request.args, ("GET", f"/repos/{REPOSITORY}"))

    @patch("swapnil_ai_labs.communications_evidence.http.client.HTTPSConnection")
    @patch("swapnil_ai_labs.communications_evidence.public_revision_deliverable")
    def test_rejects_unknown_category_and_untrusted_metric_payloads(self, commit, https):
        with self.assertRaises(ValueError):
            communications_deliverable("growth", REVISION)
        commit.assert_not_called()
        commit.return_value = {"source_url": "fixture", "paths_truncated": True, "changed_paths": []}
        response = https.return_value.getresponse.return_value
        response.status = 302
        with self.assertRaisesRegex(ValueError, "HTTP 302"):
            communications_deliverable("marketing_analytics", REVISION)
        response.status = 200
        response.read.return_value = json.dumps({
            "full_name": "somebody/else", "private": False, "stargazers_count": 2, "forks_count": 1,
        }).encode()
        with self.assertRaisesRegex(ValueError, "unexpected public repository"):
            communications_deliverable("marketing_analytics", REVISION)
        video = communications_deliverable("video_production", REVISION)
        self.assertEqual(len(video["shots"]), 1)
        self.assertTrue(video["paths_truncated"])
