-- Administrative grants; the runtime may read only its grant records.
CREATE TABLE tycoon.gm_grant (
 principal text NOT NULL CHECK(length(btrim(principal))>0),
 db_role name NOT NULL,
 campaign_id uuid NOT NULL REFERENCES tycoon.campaign(campaign_id),
 enabled boolean NOT NULL DEFAULT true,
 allowed_kinds text[] NOT NULL,
 PRIMARY KEY(principal,db_role),
 CHECK(array_position(allowed_kinds,NULL) IS NULL)
);
ALTER TABLE tycoon.gm_grant ENABLE ROW LEVEL SECURITY;
CREATE POLICY gm_grant_own_role ON tycoon.gm_grant FOR SELECT USING (db_role=current_user);
CREATE TABLE tycoon.operation_principal (
 request_id uuid PRIMARY KEY REFERENCES tycoon.operation(request_id),
 principal text NOT NULL,
 db_role name NOT NULL
);
REVOKE ALL ON tycoon.gm_grant,tycoon.operation_principal FROM PUBLIC;
