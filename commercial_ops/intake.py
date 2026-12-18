"""Private intake boundary. No HTTP listener, credentials, dispatch or automatic approval."""
import hashlib
import hmac
import json
import re
from uuid import UUID

# The gateway supplies workspace, source fingerprint, trusted role and evidence IDs.
# Contact address remains in the authorized source vault. Never store free text here.
def prepare(body, *, key, source, workspace, evidence, elapsed, suppressed):
    if not isinstance(key, bytes) or len(key) < 32 or not source or suppressed is not False:
        raise PermissionError('unavailable or suppressed')
    if not isinstance(body, bytes) or len(body)>2048 or not 2 <= elapsed <= 3600:
        raise ValueError('invalid submission')
    def unique(pairs):
        if len(dict(pairs)) != len(pairs):
            raise ValueError('duplicate field')
        return dict(pairs)
    data=json.loads(body,object_pairs_hook=unique)
    if not isinstance(data,dict) or set(data)!={'request','email','crm','volume','owner','consent','fax'}:
        raise ValueError('schema')
    if data['fax']!='' or data['consent'] is not True or type(data['owner']) is not bool:
        raise ValueError('consent or spam')
    if data['crm'] not in ('hubspot','highlevel','other') or type(data['volume']) is not int or not 1<=data['volume']<=1000000:
        raise ValueError('scope')
    mail=data['email']
    if not isinstance(mail,str) or len(mail)>254 or '..' in mail or not re.fullmatch(
            r"[A-Za-z0-9_+%-]+(?:[.][A-Za-z0-9_+%-]+)*@[a-zA-Z0-9]+(?:[-][a-zA-Z0-9]+)*(?:[.][a-zA-Z0-9]+(?:[-][a-zA-Z0-9]+)*)*[.][A-Za-z]{2,63}",mail):
        raise ValueError('email')
    def digest(kind,value):
        return hmac.new(key,f'{UUID(workspace)}:{kind}:{value}'.encode(),hashlib.sha256).hexdigest()
    return (str(UUID(workspace)),str(UUID(data['request'])),digest('address',mail.lower()),
            digest('source',source),digest('payload',json.dumps(data,sort_keys=True)),
            str(UUID(evidence)),data['crm'],data['volume'],data['owner'])

def persist(connection, prepared):
    """Use a trusted transaction with an authorized workspace. No fallback writes."""
    with connection.transaction():
        with connection.cursor() as cur:
            cur.execute("select sal_ops.record_intake(%s,%s,%s,%s,%s,%s,%s,%s,%s)",prepared)
            return cur.fetchone()[0]

def contact_payload(platform,email,location=None):
    """Offline mapping only. Transport, token and permission checks deliberately absent."""
    if platform=='hubspot':
        return '/crm/v3/objects/contacts/batch/upsert',{'inputs':[
            {'idProperty':'email','id':email,'properties':{'email':email}}]}
    if platform=='highlevel' and location:
        return '/contacts/upsert',{'email':email,'locationId':location}
    raise ValueError('unsupported platform or missing location')

def followup(*,replied,booked,consent,open_quote,suppressed,state_fresh):
    if any(x is not False for x in (replied,booked,suppressed)):
        return 'stop'
    if not all(x is True for x in (consent,open_quote,state_fresh)):
        return 'hold'
    return 'draft_only'

def receive_signed(body, signature, sent_at, *, now, signing_key, connection, context):
    """Trusted gateway call only. No public endpoint. Gateway binds IP, workspace,
    challenge age, consent reference and suppression result before invocation.
    Sender retries transient DB failures using the original request UUID.
    """
    if (not isinstance(body,bytes) or len(body)>2048 or type(sent_at) is not int
            or type(now) is not int or abs(now-sent_at)>300 or not isinstance(signing_key,bytes)
            or len(signing_key)<32 or signing_key==context['key']
            or not isinstance(signature,str) or not re.fullmatch('[0-9a-f]{64}',signature)):
        raise PermissionError('invalid envelope')
    signed=str(sent_at).encode()+b'.'+context['workspace'].encode()+b'.'+body
    if not hmac.compare_digest(signature,hmac.new(signing_key,signed,hashlib.sha256).hexdigest()):
        raise PermissionError('invalid envelope')
    prepared=prepare(body,**context)
    return persist(connection,prepared)
