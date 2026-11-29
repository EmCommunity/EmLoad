"""Place pairing records directly into EmLoad iOS over USB.

Mirrors the "Place" action in iLoader: instead of exporting a private pairing
file to the Mac for the user to import through the Files app, write it into the
EmLoad iOS app's Documents container so the app finds it on next launch.

The Lockdown record comes from the desktop pairing step. A Remote Pairing
(RPPairing) record has a different format and can only be placed when the user
supplies an existing one (``remote_data``).
"""

from __future__ import annotations

import base64
import binascii
from typing import Any

from . import _asyncutil, lockdown
from .errors import EmLoadError

#: Release and debug bundle identifiers produced by the EmLoad iOS project.
BUNDLE_IDS = (
    "com.emiry.EmLoad",
    "com.emiry.EmLoad.S32Z3HMYVQ",
)

#: PairingFileManager in EmLoad iOS looks for these names in Documents.
LOCKDOWN_FILENAME = "PairingFile_Lockdown.plist"
RP_FILENAME = "PairingFile_RemoteRP.plist"


def _decode(value: Any, label: str) -> bytes | None:
    if value is None:
        return None
    if not isinstance(value, str) or not value:
        raise EmLoadError(f"No {label} pairing data was provided.")
    try:
        payload = base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise EmLoadError(f"The {label} pairing data is not valid base64.") from exc
    if not payload:
        raise EmLoadError(f"The {label} pairing data is empty.")
    return payload


def place_pairing_file(params: dict[str, Any]) -> dict[str, Any]:
    """Write pairing files into EmLoad iOS's Documents directory.

    ``data`` is the base64 lockdown plist produced by the desktop pairing step.
    ``remote_data``, when supplied, is a base64 RPPairing plist. No copy is
    written to the Mac's filesystem.
    """
    lockdown_payload = _decode(params.get("data"), "lockdown")
    if lockdown_payload is None:
        raise EmLoadError("No pairing data was provided.")
    remote_payload = _decode(params.get("remote_data"), "remote pairing")

    udid = params.get("udid") or None
    if udid is not None and not isinstance(udid, str):
        raise EmLoadError("'udid' must be a string.")
    requested = params.get("bundle_id")
    candidates = [requested] if isinstance(requested, str) and requested else list(BUNDLE_IDS)

    files: list[tuple[str, bytes]] = [(LOCKDOWN_FILENAME, lockdown_payload)]
    if remote_payload is not None:
        files.append((RP_FILENAME, remote_payload))

    async def _place() -> dict[str, Any]:
        from pymobiledevice3.services.house_arrest import HouseArrestService

        client = await lockdown.create(udid)
        try:
            errors: list[str] = []
            for bundle_id in candidates:
                afc: Any = None
                try:
                    afc = await HouseArrestService.create(
                        client, bundle_id, documents_only=True
                    )
                    placed: list[str] = []
                    for filename, payload in files:
                        await afc.set_file_contents(filename, payload)
                        placed.append(f"Documents/{filename}")
                    return {
                        "status": "ok",
                        "bundle_id": bundle_id,
                        "paths": placed,
                    }
                except Exception as exc:  # noqa: BLE001 - try the next bundle id
                    errors.append(f"{bundle_id}: {exc}")
                finally:
                    if afc is not None:
                        try:
                            await afc.close()
                        except Exception:  # noqa: BLE001 - best-effort cleanup
                            pass
            detail = "; ".join(errors) if errors else "no candidate bundle identifiers"
            raise EmLoadError(f"Could not place the pairing file in EmLoad iOS ({detail}).")
        finally:
            await lockdown.close(client)

    return _asyncutil.run(_place())
