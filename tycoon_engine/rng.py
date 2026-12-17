"""Private deterministic RNG; no standalone public draw objective.

Counter changes and frozen selection receipts are committed only as part of
the originating authorized operation. HMAC domain separation and rejection
sampling avoid cross-stream coupling and modulo bias.
"""
import hmac
from uuid import UUID
from psycopg.types.json import Jsonb
from .persistence import StateError, canonical

ALGORITHM="hmac-sha256-v1"
SPACE=1<<256


def validate_choices(choices):
    result=[]
    seen=set()
    total=0
    for key,weight in choices:
        if (not isinstance(key,str) or not key or key in seen
                or type(weight) is not int or weight<=0):
            raise StateError("invalid weighted selection")
        seen.add(key)
        result.append([key,weight])
        total+=weight
    if not 0<total<=SPACE:
        raise StateError("invalid total selection weight")
    return result,total


def select(seed,stream,counter,purpose,choices):
    choices,total=validate_choices(choices)
    if (len(seed)!=32 or not isinstance(stream,str) or not stream
        or not isinstance(purpose,str) or not purpose
        or type(counter) is not int or not 0<=counter<2**63-1):
        raise StateError("invalid random stream context")
    limit=SPACE-SPACE%total
    attempt=0
    while True:
        message=canonical([ALGORITHM,stream,counter,purpose,attempt]).encode("utf-8")
        number=int.from_bytes(hmac.digest(seed,message,"sha256"),"big")
        if number<limit:
            index=number%total
            break
        attempt+=1
    for key,weight in choices:
        if index<weight:
            return key
        index-=weight
    raise StateError("invalid weighted result")


def seed_for(conn,campaign_id):
    row=conn.execute("SELECT algorithm,seed FROM tycoon.rng_seed WHERE campaign_id=%s",
                     (campaign_id,)).fetchone()
    if not row or row["algorithm"]!=ALGORITHM:
        raise StateError("private RNG not initialized")
    return bytes(row["seed"])


class RandomPlan:
    """Used under the campaign coordinator's transaction lock."""
    def __init__(self,conn,campaign_id,request_id):
        self.conn,self.request_id=conn,request_id
        self.seed=seed_for(conn,campaign_id)
        self.counters={}
        self.draws=[]
        self.ids=set()

    def draw(self,draw_id,stream,purpose,choices):
        if not isinstance(draw_id,UUID) or draw_id in self.ids or self.conn.execute(
            "SELECT 1 FROM tycoon.rng_draw WHERE draw_id=%s",(draw_id,)).fetchone():
            raise StateError("random source already selected or invalid")
        choices,_=validate_choices(choices)
        if stream not in self.counters:
            row=self.conn.execute("SELECT next_counter FROM tycoon.rng_stream WHERE stream=%s",
                                  (stream,)).fetchone()
            self.counters[stream]=row["next_counter"] if row else 0
        counter=self.counters[stream]
        selected=select(self.seed,stream,counter,purpose,choices)
        self.counters[stream]=counter+1
        self.ids.add(draw_id)
        self.draws.append((draw_id,self.request_id,stream,counter,purpose,Jsonb(choices),selected))
        return selected

    def apply(self):
        with self.conn.cursor() as cur:
            cur.executemany("""INSERT INTO tycoon.rng_stream(stream,next_counter) VALUES (%s,%s)
                ON CONFLICT(stream) DO UPDATE SET next_counter=excluded.next_counter""",
                sorted(self.counters.items()))
            cur.executemany("""INSERT INTO tycoon.rng_draw
                (draw_id,request_id,stream,counter,purpose,choices,selected)
                VALUES (%s,%s,%s,%s,%s,%s,%s)""",self.draws)


def verify_draws(conn,campaign_id,request_id):
    rows=conn.execute("SELECT * FROM tycoon.rng_draw WHERE request_id=%s ORDER BY stream,counter",
                      (request_id,)).fetchall()
    if not rows:
        return {}
    seed=seed_for(conn,campaign_id)
    last={}
    result={}
    for row in rows:
        stream,counter=row["stream"],row["counter"]
        if (stream in last and counter!=last[stream]+1
            or select(seed,stream,counter,row["purpose"],row["choices"])!=row["selected"]):
            raise StateError("independent random selection verification failed")
        last[stream]=counter
        result[row["draw_id"]]=row
    for stream,counter in last.items():
        cursor=conn.execute("SELECT next_counter FROM tycoon.rng_stream WHERE stream=%s",
                            (stream,)).fetchone()
        if not cursor or cursor["next_counter"]!=counter+1:
            raise StateError("independent random cursor verification failed")
    return result
