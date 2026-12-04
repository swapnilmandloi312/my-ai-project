"""Host-side, fail-closed convenience client. Server checks remain authoritative."""
from dataclasses import dataclass
from threading import Lock
from time import time

from secure_service.service import CATEGORIES, valid_id


class LocalPolicyDenied(Exception):
    """The client did not dispatch an operation."""


@dataclass(frozen=True)
class Admission:
    stopped: bool = False
    revoked: bool = False


@dataclass(frozen=True)
class ReadScope:
    records: frozenset[tuple[str, str]]
    expires_at: float
    attempt_budget: int

    def __post_init__(self):
        if not isinstance(self.records, frozenset) or not self.records:
            raise ValueError("provide explicit immutable record scope")
        if any(type(item) is not tuple or len(item) != 2
               or type(item[0]) is not str or item[0] not in CATEGORIES
               or not valid_id(item[1]) for item in self.records):
            raise ValueError("invalid scoped record")
        if type(self.expires_at) not in (float, int) or not 0 < self.expires_at < float("inf"):
            raise ValueError("provide finite positive expiry in epoch seconds")
        if type(self.attempt_budget) is not int or not 1 <= self.attempt_budget <= 1_000_000:
            raise ValueError("provide bounded attempt budget")


def read_envelope(category, record_id, request_id):
    """Build an envelope from trusted host intent, never result text or model claims."""
    if type(category) is not str or category not in CATEGORIES or not valid_id(record_id) or not valid_id(request_id):
        raise ValueError("invalid host read request")
    return {
        "version": "1.0", "request_id": request_id, "category": category, "record_id": record_id,
        "proposal": {"version": "1.0", "action": "read_record", "category": category, "record_id": record_id},
    }


class ReadClient:
    """Admit a scoped read once; the supplied transport owns authentication."""

    def __init__(self, scope, transport, admission, *, clock=time):
        if not isinstance(scope, ReadScope) or not all(callable(x) for x in (transport, admission, clock)):
            raise ValueError("scope and trusted host callbacks required")
        self._scope = scope
        self._transport = transport
        self._admission = admission
        self._clock = clock
        self._remaining = scope.attempt_budget
        self._lock = Lock()

    def read(self, category, record_id, request_id):
        envelope = read_envelope(category, record_id, request_id)
        with self._lock:
            try:
                state = self._admission()
                now = self._clock()
            except Exception as error:
                raise LocalPolicyDenied("policy_unavailable") from error
            if type(state) is not Admission or type(state.stopped) is not bool or type(state.revoked) is not bool:
                raise LocalPolicyDenied("policy_unavailable")
            if state.stopped:
                raise LocalPolicyDenied("stopped")
            if state.revoked:
                raise LocalPolicyDenied("revoked")
            if type(now) not in (float, int) or not 0 <= now < float("inf"):
                raise LocalPolicyDenied("policy_unavailable")
            if now >= self._scope.expires_at:
                raise LocalPolicyDenied("expired")
            if (category, record_id) not in self._scope.records:
                raise LocalPolicyDenied("outside_scope")
            if self._remaining < 1:
                raise LocalPolicyDenied("budget_exhausted")
            self._remaining -= 1
        # An admitted attempt is charged even if the transport fails. This is not
        # distributed enforcement; a state change cannot cancel an admitted attempt.
        return self._transport(envelope)
