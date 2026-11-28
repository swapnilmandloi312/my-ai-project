# Private retrieval benchmark bundle

Compare source order, plain term overlap, and the repository’s existing BM25 selector. The three scenarios test exact terminology, paraphrases, and an expected target that cannot fit. Each condition repeats 24 seeded source-order permutations of a fixed document set, so the rows measure behavior across orderings of these authored examples. The benchmark uses three whitespace word budgets and emits 648 method-by-case decisions.

From the repository root:

```sh
revision=$(git rev-parse HEAD)
python -m research.retrieval_review build /tmp/swapnil-retrieval-review --revision "$revision"
python -m research.retrieval_review verify /tmp/swapnil-retrieval-review --revision "$revision"
```

The output directory must be new. It contains a Markdown review draft, raw decisions, stratified counts, and a manifest with the source revision and file hashes. Verification regenerates each file and compares bytes. The stated commit is a caller-supplied label, so run from that commit in a clean checkout for review. CI builds and verifies an ephemeral bundle without uploading it. Hand off or publish the draft only after author review.
