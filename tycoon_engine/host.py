"""Source-linked host awakening, using the existing operation and cash ledger.

This is the first lifecycle slice. It issues exact entitlements without drawing
or specifying any award. Other approved host functions remain implementation
gates. Legacy synthetic fixture System rules are not used for host campaigns.
"""
from dataclasses import dataclass
from collections.abc import Mapping
from fractions import Fraction
from uuid import UUID,uuid5

from .persistence import Context,StateError,canonical,_payload
from .economy import currencies,_accounts,_text,_positive,_settle,_serial

CLASSES=("standard","premium","supreme")


def config(package):
    if "system" not in package.capabilities:
        return None
    system=package.configuration["system"]
    c=system.get("host")
    if c is None:
        return None
    # Do not accidentally enable the fixture's trigger-time rewards or static
    # rebates in a campaign with a dormant/active host lifecycle.
    if any(system.get(k) for k in ("progression_rewards","spending_benefits","milestones","evolution")):
        raise StateError("legacy System rules cannot be mixed with host lifecycle")
    required={"actor_id","currency","account","issuer","cash_grant_minor","level","evolution","sp","credits"}
    if not isinstance(c,Mapping) or set(c)!=required:
        raise StateError("invalid host configuration")
    for key in ("actor_id","currency","account","issuer"):
        _text(c[key])
    if c["currency"] not in currencies(package):
        raise StateError("unsupported host currency")
    _positive(c["cash_grant_minor"])
    _positive(c["level"])
    for key in ("evolution","sp"):
        if type(c[key]) is not int or c[key]<0:
            raise StateError("invalid host initial quantity")
    credits=c["credits"]
    if (not isinstance(credits,Mapping) or set(credits)-set(CLASSES)
        or any(type(n) is not int or n<=0 for n in credits.values())):
        raise StateError("invalid initial draw credit terms")
    return c


def host_accounts(conn,c):
    accounts=_accounts(conn,c["issuer"],c["account"],c["currency"],opening=True)
    if accounts[c["account"]]["owner_id"]!=c["actor_id"]:
        raise StateError("host grant destination ownership mismatch")
    return accounts


def initialize(conn,package):
    c=config(package)
    if c is None:
        return
    if not conn.execute("SELECT 1 FROM tycoon.character WHERE id=%s",(c["actor_id"],)).fetchone():
        raise StateError("unknown initial host")
    host_accounts(conn,c)
    from .host_daily import config as daily_config
    daily_config(package)
    conn.execute("INSERT INTO tycoon.system_host(actor_id,status) VALUES (%s,'dormant')",(c["actor_id"],))


def read(conn,package,actor_id):
    c=config(package)
    if c is None or c["actor_id"]!=actor_id:
        raise StateError("host lifecycle unavailable")
    row=conn.execute("SELECT * FROM tycoon.system_host WHERE actor_id=%s",(actor_id,)).fetchone()
    if row is None:
        raise StateError("host lifecycle not initialized")
    return row


def require_active(conn,package,actor_id):
    c=config(package)
    if c is not None and read(conn,package,actor_id)["status"]!="active":
        raise StateError("host is not awakened")


def view(conn,package,actor_id):
    row=read(conn,package,actor_id)
    result={"actor_id":actor_id,"status":row["status"]}
    if row["status"]=="active":
        counts={k:0 for k in CLASSES}
        for r in conn.execute("""SELECT credit_class,count(*) AS n FROM tycoon.system_draw_credit
            WHERE actor_id=%s AND status='available' GROUP BY credit_class""",(actor_id,)).fetchall():
            counts[r["credit_class"]]=int(r["n"])
        result.update(awakening_tick=row["awakening_tick"],level=str(int(row["level"])),
                      evolution=str(int(row["evolution"])),
                      xp=str(Fraction(int(row["xp_n"]),int(row["xp_d"]))),
                      sp=str(int(row["sp"])),credits=counts)
    return result


@dataclass(frozen=True)
class AwakenHost:
    context: Context
    actor_id: str
    cause_request: UUID
    authority_ref: str

    def payload(self):
        if not isinstance(self.cause_request,UUID):
            raise StateError("invalid awakening evidence identity")
        return _payload(self,"awaken_host",actor_id=_text(self.actor_id),cause_request=str(self.cause_request))


def evidence(conn,binding,cause,base_revision):
    row=conn.execute("""SELECT generation,base_revision,result_revision,verified FROM tycoon.operation
        WHERE request_id=%s""",(cause,)).fetchone()
    if (not row or not row["verified"] or row["generation"]!=binding["generation"]
        or not row["base_revision"]<row["result_revision"]<=base_revision):
        raise StateError("awakening requires prior verified meaningful scene evidence")


def grant_rows(binding,c,request_id):
    source=uuid5(binding["campaign_id"],canonical(["host_awakening",c["actor_id"]]))
    tick=binding["tick"]
    cash=dict(id=source,request_id=request_id,kind="system_credit",currency=c["currency"],
        payer=c["issuer"],recipient=c["account"],amount=c["cash_grant_minor"],purpose="host_awakening",
        tick=tick,asset_id=None,original_id=None,external=False)
    credits=[]
    ordinal=0
    for kind in CLASSES:
        for _ in range(c["credits"].get(kind,0)):
            credits.append(dict(id=uuid5(source,canonical(["draw_credit",ordinal])),actor_id=c["actor_id"],
                credit_class=kind,source_request=request_id,source_ordinal=ordinal,status="available"))
            ordinal+=1
    return cash,credits


def initial_public(c,tick):
    return dict(actor_id=c["actor_id"],status="active",awakening_tick=tick,
        level=str(c["level"]),evolution=str(c["evolution"]),xp="0",sp=str(c["sp"]),
        credits={k:c["credits"].get(k,0) for k in CLASSES})


def plan(conn,binding,request,package):
    c=config(package)
    if c is None or request.actor_id!=c["actor_id"]:
        raise StateError("unknown host")
    if read(conn,package,request.actor_id)["status"]!="dormant":
        raise StateError("host already awakened")
    evidence(conn,binding,request.cause_request,request.context.revision)
    accounts=host_accounts(conn,c)
    from .host_daily import PERIOD,INTERVAL
    if binding["tick"]+INTERVAL>2**63-1:
        raise StateError("host day outside supported time range")
    cash,credits=grant_rows(binding,c,request.context.request_id)
    balances={k:int(v["balance"]) for k,v in accounts.items()}
    balances[cash["payer"]]-=cash["amount"]
    balances[cash["recipient"]]+=cash["amount"]
    details={"kind":"host_awakening","host":initial_public(c,binding["tick"]),
             "settlement":_serial(cash),"balances":{k:str(v) for k,v in balances.items()},
             "cause_request":str(request.cause_request),"credit_ids":[str(r["id"]) for r in credits]}
    def apply():
        _settle(conn,cash,balances)
        conn.execute("INSERT INTO tycoon.period VALUES (%s,%s,'fixed',%s)",
                     (PERIOD,binding["tick"]+INTERVAL,INTERVAL))
        conn.execute("""UPDATE tycoon.system_host SET status='active',awakening_tick=%s,
            awakening_request=%s,cause_request=%s,level=%s,evolution=%s,sp=%s WHERE actor_id=%s""",
            (binding["tick"],request.context.request_id,request.cause_request,c["level"],c["evolution"],c["sp"],c["actor_id"]))
        with conn.cursor() as cur:
            cur.executemany("""INSERT INTO tycoon.system_draw_credit
                (id,actor_id,credit_class,source_request,source_ordinal,status)
                VALUES (%(id)s,%(actor_id)s,%(credit_class)s,%(source_request)s,%(source_ordinal)s,%(status)s)""",credits)
    return binding["tick"],True,details,apply


def verify(conn,binding,op,data,package):
    c=config(package)
    if c is None or c["actor_id"]!=data["actor_id"]:
        raise StateError("awakening host verification failed")
    cause=UUID(data["cause_request"])
    evidence(conn,binding,cause,op["base_revision"])
    cash,credits=grant_rows(binding,c,op["request_id"])
    receipt=op["receipt"]
    row=read(conn,package,c["actor_id"])
    if (row["awakening_request"]!=op["request_id"] or row["cause_request"]!=cause
        or row["xp_n"]!=0 or row["xp_d"]!=1 or row["xp_highwater"]!=0
        or view(conn,package,c["actor_id"])!=initial_public(c,binding["tick"])
        or receipt["host"]!=initial_public(c,binding["tick"])
        or receipt["cause_request"]!=str(cause)):
        raise StateError("awakening state verification failed")
    rows=conn.execute("SELECT * FROM tycoon.settlement WHERE request_id=%s",(op["request_id"],)).fetchall()
    if len(rows)!=1 or _serial(rows[0])!=_serial(cash) or receipt["settlement"]!=_serial(cash):
        raise StateError("awakening grant verification failed")
    postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",
                          (cash["id"],)).fetchall()
    if {r["account_id"]:int(r["delta"]) for r in postings}!={cash["payer"]:-cash["amount"],cash["recipient"]:cash["amount"]}:
        raise StateError("awakening posting verification failed")
    accounts=host_accounts(conn,c)
    if receipt["balances"]!={k:str(int(v["balance"])) for k,v in accounts.items()}:
        raise StateError("awakening balance verification failed")
    actual=conn.execute("""SELECT * FROM tycoon.system_draw_credit WHERE actor_id=%s
        ORDER BY source_ordinal""",(c["actor_id"],)).fetchall()
    if actual!=credits or receipt["credit_ids"]!=[str(r["id"]) for r in credits]:
        raise StateError("awakening entitlement verification failed")
    from .host_daily import PERIOD,INTERVAL
    period=conn.execute("SELECT * FROM tycoon.period WHERE id=%s",(PERIOD,)).fetchone()
    if not period or period["next_tick"]!=binding["tick"]+INTERVAL or period["cadence"]!="fixed" or period["interval_ticks"]!=INTERVAL:
        raise StateError("awakening daily cursor verification failed")
    if conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(op["request_id"],)).fetchone():
        raise StateError("awakening must not generate an undiscovered award")
