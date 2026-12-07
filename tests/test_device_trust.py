"""USB attach should raise the on-device "Trust This Computer?" dialog."""

from __future__ import annotations

import time

from emload import device, rpc
from emload.errors import EmLoadError


class _FakeWriter:
    def __init__(self):
        self.events: list[dict] = []

    def send(self, payload: dict) -> None:
        self.events.append(payload)


def _install_lockdown_stub(monkeypatch, outcome):
    """Replace pymobiledevice3's lockdown opener; return the call record."""
    import pymobiledevice3.exceptions as exc
    import pymobiledevice3.lockdown as lockdown_mod

    calls: list[dict] = []
    closed: list[object] = []

    class _Client:
        pass

    async def fake_create(**kwargs):
        calls.append(kwargs)
        if outcome == "pending":
            raise exc.PairingDialogResponsePendingError()
        if outcome == "other":
            raise EmLoadError("boom")
        return _Client()

    async def fake_close(client):
        closed.append(client)

    monkeypatch.setattr(lockdown_mod, "create_using_usbmux", fake_create)
    monkeypatch.setattr(device.lockdown, "close", fake_close)
    return calls, closed


def test_prompt_trust_forces_usb_pair_request_without_waiting(monkeypatch):
    calls, closed = _install_lockdown_stub(monkeypatch, "pending")

    assert device.prompt_trust("USB-SERIAL") == "prompted"

    assert calls == [{
        "serial": "USB-SERIAL",
        "connection_type": "USB",
        "autopair": True,
        "pair_timeout": 0.0,
    }]
    # Nothing was paired, so there is no client to close.
    assert closed == []


def test_prompt_trust_closes_an_already_paired_client(monkeypatch):
    calls, closed = _install_lockdown_stub(monkeypatch, "paired")

    assert device.prompt_trust("USB-SERIAL") == "trusted"

    assert len(calls) == 1
    assert len(closed) == 1


def test_prompt_trust_reports_other_failures(monkeypatch):
    _install_lockdown_stub(monkeypatch, "other")

    assert device.prompt_trust("USB-SERIAL") == "failed: EmLoadError: boom"


def _handlers(monkeypatch):
    monkeypatch.setattr(rpc, "_enrich", lambda entries: [
        {**e, "info": {}} for e in entries
    ])
    monkeypatch.setattr(
        rpc.provision,
        "ensure_provisioned_for_device",
        lambda serial: {"status": "ok"},
    )
    monkeypatch.setattr(rpc, "_read_config", lambda: {})
    writer = _FakeWriter()
    return rpc.Handlers(writer), writer


def test_attach_prompts_only_new_usb_devices(monkeypatch):
    prompted: list[str] = []
    monkeypatch.setattr(
        device, "prompt_trust", lambda serial: prompted.append(serial) or "prompted"
    )
    handlers, writer = _handlers(monkeypatch)

    handlers._handle_devices([
        {"serial": "AAA", "connection_type": "USB"},
        {"serial": "BBB", "connection_type": "Network"},
    ])

    assert prompted == ["AAA"]
    assert any(e.get("event") == "log" and "trust dialog" in e["message"] for e in writer.events)
    assert any(e.get("event") == "devices" for e in writer.events)

    # A second event for the same devices must not prompt again.
    handlers._handle_devices([
        {"serial": "AAA", "connection_type": "USB"},
        {"serial": "BBB", "connection_type": "Network"},
    ])
    assert prompted == ["AAA"]


def test_attach_prompts_again_after_reconnect(monkeypatch):
    prompted: list[str] = []
    monkeypatch.setattr(
        device, "prompt_trust", lambda serial: prompted.append(serial) or "prompted"
    )
    handlers, _writer = _handlers(monkeypatch)

    handlers._handle_devices([{"serial": "AAA", "connection_type": "USB"}])
    handlers._handle_devices([])
    handlers._handle_devices([{"serial": "AAA", "connection_type": "USB"}])

    assert prompted == ["AAA", "AAA"]


def test_watch_start_seeds_devices_already_connected(monkeypatch):
    monkeypatch.setattr(
        device,
        "list_devices",
        lambda: [{"serial": "AAA", "connection_type": "USB"}],
    )
    prompted: list[str] = []
    monkeypatch.setattr(
        device, "prompt_trust", lambda serial: prompted.append(serial) or "prompted"
    )
    monkeypatch.setattr(
        rpc.device,
        "run_usbmux_watch",
        lambda emit, stop: stop.wait(),
    )
    handlers, _writer = _handlers(monkeypatch)

    handlers.watch_start({})
    try:
        # The initial listing is handled on the devices pool; wait briefly.
        for _ in range(50):
            if prompted:
                break
            time.sleep(0.01)
    finally:
        handlers.watch_stop({})
        handlers.close()

    assert prompted == ["AAA"]
