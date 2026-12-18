import unittest
from commercial_ops.partner import model

class PartnerTest(unittest.TestCase):
    def test_margin(self):
        self.assertEqual(model(30,25,0,1500)["minimum_fee"],1500)
        self.assertIsNone(model(1,25,0,0)["margin_percent"])
        self.assertEqual(model(10,25,50,250)["gross_profit"],-50)
        for bad in [-1, 100, True]:
            with self.assertRaises(ValueError):
                model(1,25,0,500,bad)
