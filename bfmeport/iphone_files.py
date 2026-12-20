"""Find iPhones and iPads and copy the game files into the app over the cable, on any computer.

Used on Windows, where Xcode's own tools do not exist. It needs pymobiledevice3 and Apple's phone driver, which comes with iTunes."""
from __future__ import annotations

import asyncio
from pathlib import PurePosixPath

from .errors import BuildError

FOLDER = "/Documents/game"
BLOCK = 4 << 20
ITUNES = "Windows cannot talk to iPhones and iPads yet. Install iTunes from Apple's website, then plug the device in again."


def our_app(apps: dict) -> str:
    """Installers such as Sideloadly change the identifier, so the app is known by its name and its program."""
    for bundle, info in sorted(apps.items()):
        if info.get("CFBundleDisplayName") == "BFME II" and info.get("CFBundleExecutable") == "bfme":
            return bundle
    return ""


async def _describe(serial: str) -> dict:
    from pymobiledevice3.exceptions import PasswordRequiredError, PyMobileDevice3Exception
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    phone = {"id": serial, "state": "untrusted", "name": "iPhone", "system": "", "free": 0, "app": "", "until": "", "developer_mode": False}
    try:
        lock = await create_using_usbmux(serial=serial, pair_timeout=1)       # also makes the phone ask "Trust This Computer?"
    except PasswordRequiredError:
        return {**phone, "state": "locked"}
    except (PyMobileDevice3Exception, OSError, asyncio.TimeoutError):
        return phone
    try:
        phone.update(state="device", name=await lock.get_value(key="DeviceName"), system=lock.product_version,
                     free=(await lock.get_value("com.apple.disk_usage")).get("AmountDataAvailable", 0))
        async with InstallationProxyService(lockdown=lock) as service:
            phone["app"] = our_app(await service.get_apps("User"))
        phone["until"] = await until(lock, phone["app"])
        phone["developer_mode"] = bool(await lock.get_value("com.apple.security.mac.amfi", "DeveloperModeStatus"))
    except (PyMobileDevice3Exception, OSError, AttributeError) as e:
        print(f"{type(e).__name__}: {e}", flush=True)                          # older systems have no Developer Mode to ask about
    finally:
        await lock.close()
    return phone


async def until(lock, bundle: str) -> str:
    """The day the app's profile ends, from the profiles the phone keeps."""
    if not bundle:
        return ""
    from pymobiledevice3.services.misagent import MisagentService
    async with MisagentService(lockdown=lock) as service:
        profiles = [p.plist for p in await service.copy_all()]
    return latest(profiles, bundle)


def latest(profiles: list[dict], bundle: str) -> str:
    """The app also stops with the certificate that signed it. Which of the profile's certificates that is cannot be seen from
    here, so the newest is assumed: the newest profile and the newest certificate give the later, still honest, end."""
    ends = []
    for p in profiles:
        if p.get("Entitlements", {}).get("application-identifier", "").partition(".")[2] == bundle:
            certificates = [certificate_end(c) for c in p.get("DeveloperCertificates", [])]
            ends.append(min([p["ExpirationDate"].replace(tzinfo=None), *([max(certificates)] if certificates else [])]))
    return max(ends).date().isoformat() if ends else ""


def certificate_end(der: bytes):
    from cryptography import x509
    certificate = x509.load_der_x509_certificate(der)
    return getattr(certificate, "not_valid_after_utc", None) and certificate.not_valid_after_utc.replace(tzinfo=None) or certificate.not_valid_after


def phones() -> list[dict]:
    async def look():
        from pymobiledevice3.exceptions import PyMobileDevice3Exception
        from pymobiledevice3.usbmux import list_devices
        try:
            serials = sorted({d.serial for d in await list_devices()})
        except (PyMobileDevice3Exception, OSError) as e:
            raise BuildError(ITUNES) from e
        return [await _describe(s) for s in serials]
    return asyncio.run(look())


async def sizes(afc, folder: str = FOLDER) -> dict[str, int]:
    """The game files already in the app, by their path inside the folder."""
    out, waiting = {}, [""]
    while waiting:
        here = waiting.pop()
        if not await afc.exists(folder + here):
            continue
        for name in await afc.listdir(folder + here):
            path = f"{here}/{name}"
            info = await afc.stat(folder + path)
            if info["st_ifmt"] == "S_IFDIR":
                waiting.append(path)
            else:
                out[path[1:]] = int(info["st_size"])
    return out


async def send(afc, files: list[dict], opened, progress, step=lambda name: None) -> int:
    """Copies what is missing. opened(f) gives a file to read that also checks it."""
    there = await sizes(afc)
    missing = [f for f in files if there.get(f["dst"]) != f["size"]]
    for folder in sorted({str(PurePosixPath(f["dst"]).parent) for f in missing}):
        await afc.makedirs(f"{FOLDER}/{folder}")
    for f in missing:
        source, handle = opened(f), await afc.fopen(f"{FOLDER}/{f['dst']}", "w")
        try:
            while data := source.read(BLOCK):
                await afc.fwrite(handle, data)
                progress(len(data))
        finally:
            await afc.fclose(handle)
    step("finish")
    there = await sizes(afc)
    lost = [f["dst"] for f in files if there.get(f["dst"]) != f["size"]]
    if lost:
        raise BuildError(f"{len(lost)} game files did not reach the phone. Keep it unlocked and plugged in, then try again: only those are sent")
    return len(missing)


def copy_games(files: list[dict], serial: str, opened, progress_for, step) -> int:
    async def work():
        from pymobiledevice3.exceptions import PyMobileDevice3Exception
        from pymobiledevice3.lockdown import create_using_usbmux
        from pymobiledevice3.services.house_arrest import HouseArrestService
        phone = await _describe(serial)
        if phone["state"] != "device":
            raise BuildError("The phone is not ready. Plug it in, unlock it and tap Trust, then try again")
        if not phone["app"]:
            raise BuildError("BFME II is not on this phone yet. Install it with Sideloadly first")
        try:
            lock = await create_using_usbmux(serial=serial)
            async with await HouseArrestService.create(lock, phone["app"], documents_only=True) as afc:
                there = await sizes(afc)
                need = sum(f["size"] - there.get(f["dst"], 0) for f in files if there.get(f["dst"]) != f["size"])
                if need > 0 and phone["free"] < need + 500_000_000:
                    raise BuildError(f"The phone needs {(need + 5e8) / 1e9:.1f} GB free, and has {phone['free'] / 1e9:.1f} GB")
                return await send(afc, files, opened, progress_for(need), step)
        except (PyMobileDevice3Exception, OSError) as e:
            print(f"{type(e).__name__}: {e}", flush=True)
            raise BuildError("The connection to the phone was lost. Keep it unlocked and plugged in, then try again: what was copied stays") from e
    return asyncio.run(work())
