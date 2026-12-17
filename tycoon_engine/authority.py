"""Application authorization after trusted transport identity verification.

No caller-supplied principal is accepted as proof of authentication. The
transport must supply an already verified principal to bind_gm. The role
and campaign grant are independently checked inside each DB transaction.
A GM grant delegates permitted operation types, not proof of player consent.
"""
from .persistence import CampaignStore,StateError,AuthorityError


class AuthorizedStore(CampaignStore):
    def __init__(self,runtime_dsn,campaign_id,package,*,principal):
        super().__init__(runtime_dsn,campaign_id,package)
        if not isinstance(principal,str) or not principal.strip():
            raise StateError("authenticated principal required")
        self._principal=principal

    def _grant(self,conn):
        row=conn.execute("""SELECT principal,db_role,allowed_kinds FROM tycoon.gm_grant
            WHERE principal=%s AND db_role=current_user AND campaign_id=%s AND enabled""",
            (self._principal,self._campaign)).fetchone()
        if not row:
            raise AuthorityError("GM access denied")
        return row

    def _binding(self,conn,lock=False):
        row=super()._binding(conn,lock)
        self._grant(conn)
        return row

    def _authorize(self,conn,data):
        grant=self._grant(conn)
        if data["kind"] not in grant["allowed_kinds"]:
            raise AuthorityError("GM operation not authorized")

    def _record_principal(self,conn,request_id):
        conn.execute("""INSERT INTO tycoon.operation_principal(request_id,principal,db_role)
            VALUES (%s,%s,current_user)""",(request_id,self._principal))

    def _authorize_replay(self,conn,request_id):
        row=conn.execute("""SELECT principal,db_role=current_user AS same_role
            FROM tycoon.operation_principal WHERE request_id=%s""",(request_id,)).fetchone()
        if not row or row["principal"]!=self._principal or not row["same_role"]:
            raise AuthorityError("operation belongs to another principal")

    def _authorize_verification(self,conn,op,data):
        self._authorize(conn,data)
        self._authorize_replay(conn,op["request_id"])


def bind_gm(runtime_dsn,campaign_id,package,*,verified_principal):
    """Trusted host entrypoint, not an MCP tool or authentication provider."""
    store=AuthorizedStore(runtime_dsn,campaign_id,package,principal=verified_principal)
    with store._connect() as conn:
        store._readonly(conn)
        store._binding(conn)
    return store
