import json
import unittest
from uuid import uuid4
from commercial_ops.intake import prepare,contact_payload,followup

class Intake(unittest.TestCase):
    def setUp(self):
        self.body=dict(request=str(uuid4()),email='test@example.invalid',crm='hubspot',
                       volume=10,owner=True,consent=True,fax='')
        self.ctx=dict(key=b'x'*32,source='synthetic',workspace=str(uuid4()),
                      evidence=str(uuid4()),elapsed=8,suppressed=False)
    def item(self,**changes):
        return prepare(json.dumps({**self.body,**changes}).encode(),**self.ctx)
    def test_minimize(self):
        initial=self.item()
        self.assertNotIn('@',str(initial))
        self.assertEqual(initial,self.item())
        self.ctx.update(workspace=str(uuid4()))
        self.assertNotEqual(initial[2],self.item()[2])
    def test_rejections(self):
        for change in [dict(volume=True),dict(volume=-1),dict(email='bad'),dict(fax='bot'),
                       dict(consent=False),dict(consent=1),dict(extra='pii'),dict(request='x')]:
            with self.assertRaises(ValueError):
                self.item(**change)
        for bad in [None,True]:
            self.ctx.update(suppressed=bad)
            with self.assertRaises(PermissionError):
                self.item()
    def test_contacts(self):
        mail=self.body['email']
        self.assertEqual(contact_payload('hubspot',mail)[1]['inputs'][0]['id'],mail)
        self.assertEqual(contact_payload('highlevel',mail,'demo')[1]['locationId'],'demo')
        with self.assertRaises(ValueError):
            contact_payload('highlevel',mail)
    def test_races(self):
        args=dict(replied=False,booked=False,suppressed=False,consent=True,open_quote=True,state_fresh=True)
        self.assertEqual(followup(**args),'draft_only')
        for k,v in args.items():
            for state in (None,not v):
                self.assertNotEqual(followup(**{**args,k:state}),'draft_only')
    def test_unsigned_and_stale(self):
        from commercial_ops.intake import receive_signed
        for now in (10,350):
            with self.assertRaises(PermissionError):
                receive_signed(json.dumps(self.body).encode(),'0'*64,10,now=now,
                               signing_key=b'z'*32,connection=None,context=self.ctx)
