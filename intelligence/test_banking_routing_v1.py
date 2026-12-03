import unittest

from intelligence import banking_routing_v1 as bench


class BankingRoutingTests(unittest.TestCase):
    def test_checksum_and_csv_reader(self):
        raw = b'text,category\n"a,b",card_arrival\n'
        self.assertEqual(bench.read_source(raw, bench.git_blob(raw)), [["a,b", "card_arrival"]])
        with self.assertRaisesRegex(ValueError, "pinned"):
            bench.read_source(raw + b" ", bench.git_blob(raw))

    def test_global_train_holdout_dedup_and_filters(self):
        def examples(label, stem, n):
            return [(stem + " safe phrase " + chr(97 + i // 26) + chr(97 + i % 26), label) for i in range(n)]
        train = sum((examples(k, stem, 90) for k, stem in zip(
            bench.LABELS, ("arrival", "transfer", "cash", "exchange"), strict=True)), [])
        test = sum((examples(k, stem, 30) for k, stem in zip(
            bench.LABELS, ("shipping", "pending", "failed", "convert"), strict=True)), [])
        test += [train[0], ("my password is unsafe", bench.LABELS[0]), ("my number is 1234", bench.LABELS[0])]
        s = bench.split_rows(train, test)
        self.assertEqual({k: len(v) for k, v in s.items()}, {"train": 200, "calibration": 80, "holdout": 96})
        text = [{w for w, _ in rows} for rows in s.values()]
        self.assertEqual(len(set.union(*text)), sum(map(len, text)))
        self.assertNotIn(bench.words(train[0][0]), text[2])
        self.assertFalse(any({"password", "number"} & set(words) for words in text[2]))

    def test_adaptive_can_fall_back_while_ablation_trusts_rule(self):
        label = bench.LABELS[0]
        s = {key: [0, 0] for key in ("fixed", *bench.LABELS)}
        s["fixed"] = [19, 20]
        model = lambda _: bench.LABELS[1]
        words = bench.words("card delivery")
        self.assertEqual(bench.infer("adaptive", words, model, s), (bench.LABELS[1], 1))
        self.assertEqual(bench.infer("uncalibrated_ablation", words, model, s), (label, 0))
        s[label] = [8, 8]
        self.assertEqual(bench.infer("adaptive", words, model, s), (label, 0))

    def test_bad_repeat_bounds(self):
        for x in (0, True, 102, 1.5):
            with self.assertRaises(ValueError):
                bench.run({}, repeats=x)


if __name__ == "__main__":
    unittest.main()
