"""Read Windows' current communications input and verify an explicitly requested unmute."""

import ctypes
from ctypes import POINTER, byref, c_int, c_long, c_uint, c_void_p, cast
from contextlib import contextmanager, ExitStack
import os
from uuid import UUID


def _guid(text):
    return (ctypes.c_ubyte * 16).from_buffer_copy(UUID(text).bytes_le)


def _method(pointer, index, *arguments):
    table = cast(pointer, POINTER(POINTER(c_void_p))).contents
    return ctypes.WINFUNCTYPE(c_long, c_void_p, *arguments)(table[index])


def _ok(hr):
    if hr < 0:
        raise OSError("Windows kunne ikke åbne lydindgangen.")


def _setting(key, name="Value", *, machine=False):
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE if machine else winreg.HKEY_CURRENT_USER, key) as handle:
            return winreg.QueryValueEx(handle, name)[0]
    except OSError:
        return None


def _friendly_name(device):
    # IPropertyStore::GetValue(PKEY_Device_FriendlyName) returns a VT_LPWSTR.
    store = c_void_p()
    _ok(_method(device, 4, c_uint, POINTER(c_void_p))(device, 0, byref(store)))
    try:
        class PropertyKey(ctypes.Structure):
            _fields_ = [("fmtid", ctypes.c_ubyte * 16), ("pid", c_uint)]
        class PropVariant(ctypes.Structure):
            _fields_ = [("vt", ctypes.c_ushort), ("reserved", ctypes.c_ushort * 3),
                        ("value", c_void_p), ("padding", c_void_p)]
        key = PropertyKey(_guid("a45c254e-df1c-4efd-8020-67d146a850e0"), 14)
        name = PropVariant()
        _ok(_method(store, 5, c_void_p, c_void_p)(store, byref(key), byref(name)))
        try:
            return ctypes.wstring_at(name.value)[:180] if name.vt == 31 and name.value else None
        finally:
            ctypes.windll.ole32.PropVariantClear(byref(name))
    finally:
        _method(store, 2)(store)


@contextmanager
def _communications_input():
    if os.name != "nt":
        raise OSError("Windows-lyd er utilgængelig.")
    ole = ctypes.windll.ole32
    # A caller that already initialized COM in another apartment may still use Core Audio.
    hr = ole.CoInitializeEx(None, 0)
    if hr != -2147417850:  # RPC_E_CHANGED_MODE
        _ok(hr)
    with ExitStack() as cleanup:
        if hr >= 0:
            cleanup.callback(ole.CoUninitialize)
        enumerator, device, volume, identifier = (c_void_p() for _ in range(4))
        _ok(ole.CoCreateInstance(byref(_guid("BCDE0395-E52F-467C-8E3D-C4579291692E")), None, 1,
                                 byref(_guid("A95664D2-9614-4F35-A746-DE8DB63617E6")), byref(enumerator)))
        cleanup.callback(_method(enumerator, 2), enumerator)  # IUnknown::Release
        _ok(_method(enumerator, 4, c_int, c_int, POINTER(c_void_p))(enumerator, 1, 2, byref(device)))
        cleanup.callback(_method(device, 2), device)
        _ok(_method(device, 5, POINTER(c_void_p))(device, byref(identifier)))
        cleanup.callback(ole.CoTaskMemFree, identifier)
        ident = ctypes.wstring_at(identifier)
        _ok(_method(device, 3, c_void_p, c_uint, c_void_p, POINTER(c_void_p))(
            device, byref(_guid("5CDF2C82-841E-4546-9722-0CF74078229A")), 23, None, byref(volume)))
        cleanup.callback(_method(volume, 2), volume)
        yield ident, volume, device


def _muted(volume):
    flag = c_int()
    _ok(_method(volume, 15, POINTER(c_int))(volume, byref(flag)))
    return bool(flag.value)


def inspect():
    report = {"name": None, "id": None, "muted": None, "blocked": False}
    if os.name != "nt":
        return report
    privacy = r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone"
    report["blocked"] = "Deny" in (_setting(privacy, machine=True), _setting(privacy),
                                    _setting(privacy + r"\NonPackaged"))
    try:
        with _communications_input() as (ident, volume, device):
            report.update(id=ident, muted=_muted(volume))
            report["name"] = _friendly_name(device)
    except OSError:
        pass
    return report


def unmute(expected):
    with _communications_input() as (ident, volume, _):
        if not expected or ident != expected:
            raise OSError("Standardmikrofonen blev ændret. Kør mikrofontjekket igen.")
        if _muted(volume):
            _ok(_method(volume, 14, c_int, c_void_p)(volume, 0, None))
        return not _muted(volume)
