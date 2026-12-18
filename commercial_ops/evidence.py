"""Pure projection for a single authorized tenant and reporting cohort.

The caller supplies verified refs from the independent evidence registry, never
from the browser. No record implies no value. USD inputs use integer cents.
"""
from datetime import datetime,timezone

FLOW = dict(zip(
    'visit assessment inquiry intake qualified discovery blueprint proposal signed delivery accepted invoice cash retention'.split(),
    'marketing marketing buyer sales_ops sales_ops sales_ops engineering sales_ops founder engineering buyer finance finance customer_success'.split()))
STAGES=tuple(FLOW)

def positive_int(value):
    return type(value) is int and 0<=value<=10**12

def project(events, *, workspace, sources, period, as_of):
    if not events or not workspace or not period:
        return {}
    deadline=datetime.fromisoformat(as_of)
    if deadline.tzinfo is None or deadline>datetime.now(timezone.utc):
        raise ValueError('invalid observation')
    seen,paths,references={},{},set()
    for row in events:
        event,case,stage,ref=(row[k] for k in ('id','case','stage','ref'))
        if not all(isinstance(k,str) and k.strip() for k in (event,case,stage,ref)):
            raise ValueError('missing identity')
        if event in seen:
            if seen[event]!=row:
                raise ValueError('conflicting replay')
            continue
        proof=sources.get(ref)
        if (not proof or proof.get('verified') is not True or proof.get('synthetic') is not False
            or proof.get('workspace')!=workspace or row.get('workspace')!=workspace
            or proof.get('record')!=row or row.get('synthetic') is not False
            or ref in references or row.get('owner')!=FLOW.get(stage) or row.get('status')!='confirmed'):
            raise ValueError('unverified, unauthorized or reused evidence')
        when=datetime.fromisoformat(row['at'])
        path=paths.setdefault(case,{})
        if (len(path)>=len(STAGES) or STAGES[len(path)]!=stage or when.tzinfo is None
            or when>deadline or (path and when<datetime.fromisoformat(list(path.values())[-1]['at']))):
            raise ValueError('invalid sequence')
        if stage=='inquiry' and row.get('reply_consent') is not True:
            raise ValueError('consent required')
        if stage=='qualified' and any(row.get(k) is not True for k in ('need','owner_confirmed','next_step')):
            raise ValueError('qualification incomplete')
        if stage in ('signed','accepted','invoice','cash'):
            if row.get('currency')!='USD' or not positive_int(row.get('cents')):
                raise ValueError('invalid amount')
            if stage=='cash' and (not row['cents'] or row['cents']>path['invoice']['cents']):
                raise ValueError('reconcile payment')
        if stage=='retention' and path['cash']['cents']!=path['invoice']['cents']:
            raise ValueError('partial payment')
        seen[event]=row
        path[stage]=row
        references.add(ref)
    out={}
    def emit(name,value,unit,rows):
        out[name]={'actual':dict(value=value,unit=unit,period=period,as_of=as_of,
            source=', '.join(sorted({r['ref'] for r in rows})),verified=True)}
    for stage,label in [('qualified','qualified'),('discovery','calls'),('proposal','proposals'),
                        ('signed','signed'),('accepted','outcomes')]:
        rows=[p[stage] for p in paths.values() if stage in p]
        if rows:
            emit(label,len(rows),'cases',rows)
    for stage,label in [('signed','signed_value'),('accepted','accepted_value'),('invoice','invoiced'),('cash','cash')]:
        rows=[p[stage] for p in paths.values() if stage in p]
        if rows:
            emit(label,sum(x['cents'] for x in rows)/100,'USD',rows)
    accepted=[p['accepted'] for p in paths.values() if 'accepted' in p]
    costs=('labor','infrastructure','software','other')
    if accepted and all(x.get('costs_closed') is True and all(positive_int(x.get(k)) for k in costs) for x in accepted):
        for k in costs:
            emit(k,sum(x[k] for x in accepted)/100,'USD',accepted)
        direct=sum(x[k] for x in accepted for k in costs)
        revenue=sum(x['cents'] for x in accepted)
        emit('delivery_cost',direct/100,'USD',accepted)
        emit('gross_profit',(revenue-direct)/100,'USD',accepted)
        if revenue:
            emit('margin',round(100*(revenue-direct)/revenue,2),'%',accepted)
    invoices=[p for p in paths.values() if 'invoice' in p]
    if invoices and all(p['invoice'].get('reconciled_through')==as_of for p in invoices):
        emit('receivable',sum(p['invoice']['cents']-p.get('cash',{}).get('cents',0) for p in invoices)/100,
             'USD',[p[k] for p in invoices for k in ('invoice','cash') if k in p])
    if 'qualified' in out and 'cash' in out:
        emit('conversion',round(100*sum('cash' in p for p in paths.values())/out['qualified']['actual']['value'],2),
             '%',[x for x in seen.values() if x['stage'] in ('qualified','cash')])
    return out

def operating_metrics(summary, *, workspace, sources):
    """Optional independently reconciled monthly statement. Never extrapolate from gaps."""
    if not summary:
        return {}
    ref=summary['ref']
    item=sources.get(ref,{})
    if (not workspace or not ref or item.get('verified') is not True or item.get('synthetic') is not False
        or item.get('workspace')!=workspace or item.get('record')!=summary
        or summary.get('workspace')!=workspace or summary.get('synthetic') is not False
        or summary.get('currency')!='USD' or not summary.get('period')):
        raise ValueError('unverified monthly evidence')
    when=datetime.fromisoformat(summary['as_of'])
    if when.tzinfo is None or when>datetime.now(timezone.utc):
        raise ValueError('invalid observation')
    out={}
    def add(key,value,unit):
        out[key]={'actual':dict(source=ref,as_of=summary['as_of'],verified=True,
                value=round(value,2),unit=unit,period=summary['period'])}
    for field,key,divisor,unit in [('founder_minutes','founder_invested',60,'hours'),
            ('available_minutes','capacity',60,'hours'),('active_monthly_cents','mrr',100,'USD')]:
        if positive_int(summary.get(field)):
            add(key,summary[field]/divisor,unit)
    for key,num,den in [('retention','retained','opening_customers'),
            ('concentration','largest_earned_cents','earned_cents'),
            ('cac','acquisition_cents','new_payers')]:
        a,b=summary.get(num),summary.get(den)
        if positive_int(a) and positive_int(b) and b:
            if key=='cac':
                add(key,a/(100*b),'USD')
            elif a<=b:
                add(key,100*a/b,'%')
            else:
                raise ValueError('impossible ratio')
    return out
