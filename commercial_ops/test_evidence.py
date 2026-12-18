import unittest
from commercial_ops.evidence import FLOW,project

class Evidence(unittest.TestCase):
    def setUp(self):
        self.at='2025-12-31T10:00:00+00:00'
        self.rows=[dict(id=str(i),case='fixture',stage=s,owner=owner,ref='fixture/'+str(i),
                   workspace='isolated',at=self.at,status='confirmed',synthetic=False)
                   for i,(s,owner) in enumerate(FLOW.items())]
        self.rows[2].update(reply_consent=True)
        self.rows[4].update(need=True,owner_confirmed=True,next_step=True)
        for i in [8,10,11,12]:
            self.rows[i].update(cents=150000,currency='USD')
        self.rows[10].update(costs_closed=True,labor=70000,infrastructure=3000,software=2000,other=0)
        self.rows[11].update(reconciled_through=self.at)
    def check(self,rows):
        # Local fixture exercises the verified branch without any production access.
        sources={r['ref']:dict(record=r.copy(),workspace='isolated',verified=True,synthetic=False) for r in rows}
        return project(rows,workspace='isolated',sources=sources,period='fixture cohort',as_of=self.at)
    def test_complete(self):
        out=self.check(self.rows+self.rows)
        self.assertEqual(out['cash']['actual']['value'],1500)
        self.assertEqual(out['margin']['actual']['value'],50)
        self.assertEqual(out['receivable']['actual']['value'],0)
        self.assertEqual(out['conversion']['actual']['value'],100)
    def test_empty_incomplete(self):
        self.assertEqual(self.check([]),{})
        self.assertNotIn('cash',self.check(self.rows[:12]))
        del self.rows[10]['labor']
        self.assertNotIn('gross_profit',self.check(self.rows))
    def test_refuse(self):
        for index,field,value in [(0,'workspace','other'),(2,'reply_consent',False),(4,'need',False),
                     (8,'owner','sales_ops'),(11,'currency','INR'),(12,'synthetic',True),(12,'cents',200000)]:
            with self.assertRaises(ValueError):
                self.check([dict(x,**{field:value}) if i==index else x for i,x in enumerate(self.rows)])
        with self.assertRaises(ValueError):
            self.check(self.rows[:3]+self.rows[4:])
