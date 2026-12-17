-- Initial development schema, installed with 001 in disposable databases.
CREATE TABLE tycoon.activity (
 id text PRIMARY KEY, start_tick bigint NOT NULL CHECK(start_tick>=0),
 end_tick bigint NOT NULL CHECK(end_tick>start_tick),
 exclusive_resources text[] NOT NULL DEFAULT '{}',
 rate_n numeric NOT NULL CHECK(rate_n>=0 AND scale(rate_n)=0),
 rate_d numeric NOT NULL CHECK(rate_d>0 AND scale(rate_d)=0),
 progress_n numeric NOT NULL DEFAULT 0 CHECK(progress_n>=0 AND scale(progress_n)=0),
 progress_d numeric NOT NULL DEFAULT 1 CHECK(progress_d>0 AND scale(progress_d)=0),
 halted boolean NOT NULL DEFAULT false
);
CREATE TABLE tycoon.appointment (
 id text PRIMARY KEY, start_tick bigint NOT NULL CHECK(start_tick>=0),
 end_tick bigint NOT NULL CHECK(end_tick>start_tick),
 required boolean NOT NULL, status text NOT NULL CHECK(status IN ('upcoming','started','completed','cancelled'))
);
CREATE TABLE tycoon.period (
 id text PRIMARY KEY, next_tick bigint NOT NULL CHECK(next_tick>=0),
 cadence text NOT NULL CHECK(cadence IN ('fixed','daily','monthly')),
 interval_ticks bigint NOT NULL CHECK(interval_ticks>=0 AND (cadence<>'fixed' OR interval_ticks>0))
);
CREATE TABLE tycoon.time_pending (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 id text NOT NULL, kind text NOT NULL CHECK(kind IN ('appointment','work_limit','resource_limit','world')),
 tick bigint NOT NULL CHECK(tick>=0), target bigint NOT NULL CHECK(target>=tick),
 appointment_id text REFERENCES tycoon.appointment(id),
 CHECK((kind='appointment')=(appointment_id IS NOT NULL))
);
CREATE TABLE tycoon.time_occurrence (
 kind text NOT NULL CHECK(kind IN ('activity_completed','activity_halted','appointment_elapsed','period_due')),
 source text NOT NULL, tick bigint NOT NULL CHECK(tick>=0),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 ordinal integer NOT NULL CHECK(ordinal>=0),
 PRIMARY KEY(kind,source,tick), UNIQUE(request_id,ordinal)
);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
