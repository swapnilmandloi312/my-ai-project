"""Build two manual-only n8n test workflows. No webhooks or credentials."""
import json
from pathlib import Path
from uuid import uuid5,NAMESPACE_URL

def build():
    js=Path('commercial_ops/replay.js').read_text().split('if(typeof module')[0]
    for name,cases in [('Intake',['duplicate','timeout','missing','consent']),
                       ('Quote',['booked','reply','stale','open'])]:
        script=js+'\nreturn '+json.dumps(cases)+'.map(s=>({json:replay(s)}))'
        def node(title,kind,params,version,x):
            return dict(id=str(uuid5(NAMESPACE_URL,name+title)),name=title,type='n8n-nodes-base.'+kind,
                        typeVersion=version,parameters=params,position=[x,0])
        obj=dict(id='Synthetic'+name+'01',name='SAL Synthetic '+name,active=False,settings={'executionOrder':'v1'},
            nodes=[node('Start','manualTrigger',{},1,0),node('Replay','code',{'jsCode':script},2,250)],
            connections={'Start':{'main':[[{'node':'Replay','type':'main','index':0}]]}})
        Path('SAL-'+name+'.json').write_text(json.dumps(obj,indent=2))

if __name__=='__main__':
    build()
