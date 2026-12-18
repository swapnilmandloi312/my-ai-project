"""Synthetic CI fixture only. Connect via local Unix socket to disposable test database."""
import json
import hmac
import secrets
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from uuid import uuid4
import psycopg
from commercial_ops.intake import prepare,persist,receive_signed

def connect():
    return psycopg.connect('host=/var/run/postgresql dbname=sal_synthetic',autocommit=True)

def run():
    w,z=str(uuid4()),str(uuid4())
    with connect() as db:
        db.execute('create role anon; create role authenticated; create schema sal_ops; create table sal_ops.workspaces(id uuid primary key)')
        db.execute('insert into sal_ops.workspaces values(%s),(%s)',(w,z))
        db.execute(Path('commercial_ops/intake.sql').read_text())
        assert not db.execute("select has_table_privilege('anon','sal_ops.intake_case','select')").fetchone()[0]
        assert not db.execute("select has_table_privilege('authenticated','sal_ops.intake_case','insert')").fetchone()[0]
        ctx=dict(key=secrets.token_bytes(32),source='fixture',workspace=w,evidence=str(uuid4()),elapsed=5,suppressed=False)
        data=dict(request=str(uuid4()),email='test@example.invalid',crm='hubspot',volume=8,owner=True,consent=True,fax='')
        def record(**change):
            return prepare(json.dumps({**data,**change}).encode(),**ctx)
        item=record()
        def race(_):
            with connect() as con:
                return persist(con,item)
        with ThreadPoolExecutor(max_workers=2) as pool:
            assert sorted(pool.map(race,range(2)))==['replay','review']
        assert persist(db,record(volume=4))=='conflict'
        assert persist(db,record(request=str(uuid4())))=='duplicate_review'
        assert persist(db,record(request=str(uuid4()),email='b@example.invalid',owner=False))=='exception'
        assert persist(db,item)=='throttled'
        ctx.update(workspace=z)
        assert persist(db,record())=='review'
        assert db.execute('select count(*) from sal_ops.intake_case').fetchone()[0]==3
        assert db.execute('select count(*) from sal_ops.intake_log').fetchone()[0]==6
        secret=secrets.token_bytes(32)
        raw=json.dumps({**data,'request':str(uuid4()),'email':'new@example.invalid'}).encode()
        signature=hmac.digest(secret,b'100.'+z.encode()+b'.'+raw,'sha256').hex()
        for expected in ('review','replay'):
            assert receive_signed(raw,signature,100,now=105,signing_key=secret,connection=db,context=ctx)==expected
        print('Signed synthetic webhook and replay passed')
        print('Synthetic private intake passed race, replay, conflict, duplicate, exception, limits and tenant isolation')

if __name__=='__main__':
    run()
