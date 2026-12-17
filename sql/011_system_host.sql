-- Independent Tycoon III host lifecycle; no host benefits before activation.
CREATE TABLE tycoon.system_host (
 actor_id text PRIMARY KEY REFERENCES tycoon.character(id),
 status text NOT NULL CHECK(status IN ('dormant','active')),
 awakening_tick bigint CHECK(awakening_tick>=0),
 awakening_request uuid UNIQUE REFERENCES tycoon.operation(request_id),
 cause_request uuid REFERENCES tycoon.operation(request_id),
 level numeric NOT NULL DEFAULT 0 CHECK(level>=0 AND scale(level)=0),
 evolution numeric NOT NULL DEFAULT 0 CHECK(evolution>=0 AND scale(evolution)=0),
 xp_n numeric NOT NULL DEFAULT 0 CHECK(xp_n>=0 AND scale(xp_n)=0),
 xp_d numeric NOT NULL DEFAULT 1 CHECK(xp_d>0 AND scale(xp_d)=0),
 xp_highwater numeric NOT NULL DEFAULT 0 CHECK(xp_highwater>=0 AND scale(xp_highwater)=0),
 sp numeric NOT NULL DEFAULT 0 CHECK(sp>=0 AND scale(sp)=0),
 CHECK((status='dormant' AND awakening_tick IS NULL AND awakening_request IS NULL
       AND cause_request IS NULL AND level=0 AND evolution=0 AND xp_n=0
       AND xp_d=1 AND xp_highwater=0 AND sp=0)
       OR (status='active' AND awakening_tick IS NOT NULL AND awakening_request IS NOT NULL
       AND cause_request IS NOT NULL AND level>=1))
);
CREATE TABLE tycoon.system_draw_credit (
 id uuid PRIMARY KEY,
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 credit_class text NOT NULL CHECK(credit_class IN ('standard','premium','supreme')),
 source_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 source_ordinal bigint NOT NULL CHECK(source_ordinal>=0),
 status text NOT NULL CHECK(status IN ('available','consumed')),
 UNIQUE(source_request,source_ordinal)
);
CREATE INDEX system_draw_credit_actor ON tycoon.system_draw_credit(actor_id,status,credit_class);
REVOKE ALL ON tycoon.system_host,tycoon.system_draw_credit FROM PUBLIC;
