from __future__ import annotations

import json
from pathlib import Path

import pytest
from pydantic import ValidationError
from test_api import AUTHORIZATION, client

from app.models import LedgerDocument

FIXTURES = json.loads(
    (Path(__file__).parents[2] / "fixtures" / "ledger_contract.json").read_text()
)


@pytest.mark.parametrize("case", FIXTURES["valid"], ids=lambda case: case["name"])
def test_shared_valid_contract(case):
    ledger = LedgerDocument.model_validate(case["ledger"]).model_dump(
        by_alias=True, mode="json"
    )
    assert ledger["transactions"][0]["price"] == 62.1
    assert ledger["transactions"][0]["asset"] == ledger["assets"][0]


@pytest.mark.parametrize("case", FIXTURES["invalid"], ids=lambda case: case["name"])
def test_shared_invalid_contract_does_not_initialize(case):
    with pytest.raises(ValidationError):
        LedgerDocument.model_validate(case["ledger"])
    with client() as api:
        response = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "invalid"},
            json={"expectedRevision": 0, "ledger": case["ledger"]},
        )
        assert response.status_code == 422
        assert api.get("/v1/portfolio", headers=AUTHORIZATION).status_code == 404
        initial = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "initialize"},
            json={"expectedRevision": 0, "ledger": FIXTURES["valid"][0]["ledger"]},
        )
        assert initial.status_code == 200
        rejected = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "invalid-after-init"},
            json={"expectedRevision": 1, "ledger": case["ledger"]},
        )
        assert rejected.status_code == 422
        assert api.get("/v1/portfolio", headers=AUTHORIZATION).json() == initial.json()


def test_same_effect_retry_returns_current_state_after_later_write():
    document = FIXTURES["valid"][0]["ledger"]
    with client() as api:
        first = {"expectedRevision": 0, "ledger": document}
        assert (
            api.put(
                "/v1/portfolio",
                headers={**AUTHORIZATION, "Idempotency-Key": "first"},
                json=first,
            ).json()["revision"]
            == 1
        )
        assert (
            api.put(
                "/v1/portfolio",
                headers={**AUTHORIZATION, "Idempotency-Key": "second"},
                json={"expectedRevision": 1, "ledger": document},
            ).json()["revision"]
            == 2
        )
        retried = api.put(
            "/v1/portfolio",
            headers={**AUTHORIZATION, "Idempotency-Key": "first"},
            json=first,
        )
        assert retried.status_code == 200
        assert retried.json()["revision"] == 2
