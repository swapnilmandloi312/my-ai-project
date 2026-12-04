# Internal solution proposal envelope

This offline tool implements the product team's first [solution engineering portfolio task](../portfolio/initiatives.json). It reuses the [read-only pilot offer](COMMERCIAL_PILOT.md) and the existing Sellbird handoff model; it does not add a sender, campaign, search provider, or transport dependency.

```sh
python -m unittest discover -s distribution -p 'test_solution_proposal.py'
python -m distribution.solution_proposal distribution/solution_proposal.demo.json --as-of 2026-12-03
python -m distribution.solution_proposal distribution/solution_proposal.demo.json --as-of 2026-12-03 --existing-domain example.com
```

The checked-in example is synthetic; the assumed volume and time illustrate arithmetic only. A researcher must manually record a genuine observation on the company's public site, verify dates and ownership, and obtain independent evidence review before setting `reviewed_first_party`. URL validation checks syntax and domain only, not ownership, HTTP availability, or the quoted fact. Use the canonical company domain; independently verify redirects, partner domains, and affiliated entities before adding an opportunity. Do not copy personal contact data or credentials into repository fixtures.

The packet separates the observed fact, pain hypothesis, proposed pilot, baseline, measurement, rollback, and hypothetical time value. It omits estimates unless assumptions are supplied. Estimated time is not verified savings or ROI. Duplicate and opt-out switches are manual inputs, not a substitute for reconciling the shared tracker and existing campaigns; the tool never initiates a send even when the packet is ready for internal review.
