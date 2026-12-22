"""FadedAI Test pairing, separate capabilities for each phone bot on the existing PC listener."""
import base64
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import sqlite3
import time
from contextlib import contextmanager
from pathlib import Path
from uuid import UUID, uuid4

PROVIDERS = {"nvidia": "nvapi-", "openrouter": "sk-or-v1-"}
NETWORKS = tuple(map(ipaddress.ip_network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10")))


def private_address(value):
    ip = ipaddress.IPv4Address(str(value))
    if not any(ip in block for block in NETWORKS):
        raise ValueError("Brug PC’ens lokale IPv4- eller Tailscale-adresse.")
    return str(ip)


def credential(provider):
    # The same device-protected secret and validation as composio_routes.
    from sweatcaster.emby_settings import _protect
    path = Path(os.environ["LOCALAPPDATA"]) / "FadedAI" / (provider + ".dpapi")
    with path.open("rb") as handle:
        raw = handle.read(4097)
    if len(raw) > 4096:
        raise ValueError
    key = _protect(raw, decrypt=True).decode()
    if not re.fullmatch(PROVIDERS[provider] + r"[A-Za-z0-9_-]{20,1000}", key):
        raise ValueError
    return key


def identifier(value):
    if not isinstance(value, str) or str(UUID(value)) != value.lower():
        raise ValueError
    return value.lower()


def cipher(key):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    return AESGCM(key)


def seal(key, purpose, payload):
    iv = os.urandom(12)
    raw = json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode()
    return base64.b64encode(iv + cipher(key).encrypt(iv, raw, purpose.encode())).decode()


class Registry:
    """No phone receives the existing full-access PC pairing token."""
    def __init__(self, base, token, *, now=time.time):
        self.path = Path(base) / "lab-computers.sqlite3"
        self.now = lambda: int(now())
        self.token = token

    @contextmanager
    def transaction(self):
        db = sqlite3.connect(self.path, isolation_level=None)
        db.row_factory = sqlite3.Row
        try:
            db.execute("BEGIN IMMEDIATE")
            db.execute("""CREATE TABLE IF NOT EXISTS links(
                id TEXT PRIMARY KEY, salt TEXT NOT NULL, owner TEXT UNIQUE, workspace TEXT UNIQUE,
                expires INTEGER, provider TEXT, grant_until INTEGER, last_used INTEGER, active INTEGER DEFAULT 0)""")
            columns = {r["name"] for r in db.execute("PRAGMA table_info(links)")}
            if "attached" not in columns:
                db.execute("ALTER TABLE links ADD COLUMN attached INTEGER NOT NULL DEFAULT 0")
            if "expected" not in columns:
                db.execute("ALTER TABLE links ADD COLUMN expected TEXT")
            db.execute("CREATE TABLE IF NOT EXISTS seen(iv TEXT PRIMARY KEY, until INTEGER)")
            db.execute("CREATE TABLE IF NOT EXISTS renewals(invitation TEXT PRIMARY KEY, previous TEXT NOT NULL)")
            db.execute("DELETE FROM seen WHERE until < ?", (self.now(),))
            db.execute("DELETE FROM links WHERE owner IS NULL AND expires < ?", (self.now(),))
            db.execute("DELETE FROM renewals WHERE invitation NOT IN (SELECT id FROM links)")
            yield db
            db.commit()
        finally:
            db.close()

    def _key(self, sid, salt):
        if not isinstance(self.token, str) or len(self.token) < 20:
            raise ValueError("Forny først den lokale parring med en stærk nøgle.")
        if salt == "revoked":
            raise ValueError
        return hmac.digest(self.token.encode(), f"FadedAI-Test/v1/{sid}/{salt}".encode(), hashlib.sha256)

    def short_token(self, salt):
        return self._key("invite", salt)[:16].hex()

    def invitation(self, address, *, replace=None, existing=None, expected=None):
        host = private_address(address)
        if existing is not None:
            existing = identifier(existing)
            if replace is not None or not isinstance(expected, str) or not re.fullmatch("[a-fA-F0-9]{8}", expected):
                raise ValueError("Kontrollér testbottens otte tegn.")
            expected = expected.lower()
        salt, expires = secrets.token_hex(32), self.now() + 300
        code = self.short_token(salt)
        sid = str(UUID(bytes=hashlib.sha256(("lab-id/" + code).encode()).digest()[:16]))
        key = hashlib.sha256(("lab-key/" + code).encode()).digest()
        cipher(key)  # fail closed before displaying a QR on an unsupported installation
        with self.transaction() as db:
            db.execute("DELETE FROM links WHERE owner IS NULL")
            db.execute("DELETE FROM renewals")
            if replace is not None:
                previous = identifier(replace)
                prior = db.execute("SELECT * FROM links WHERE id=? AND owner IS NOT NULL", (previous,)).fetchone()
                if not prior:
                    raise ValueError
                db.execute("INSERT INTO renewals VALUES (?,?)", (sid, previous))
            if existing and db.execute("SELECT 1 FROM links WHERE workspace=?", (existing,)).fetchone():
                raise ValueError("Arbejdsrummet er allerede tilknyttet.")
            db.execute("INSERT INTO links(id,salt,expires,workspace,attached,expected) VALUES (?,?,?,?,?,?)",
                       (sid, salt, expires, existing, int(existing is not None), expected))
        ticket = {"address": host, "version": 1, "id": sid, "expires": expires,
                  "secret": base64.b64encode(key).decode(), "code": code}
        if existing:
            ticket.update(existing=existing, expected=expected)
        elif replace is not None and prior["attached"]:
            ticket.update(existing=prior["workspace"], expected=prior["owner"][:8])
        return ticket

    def list(self, *, include_revoked=False):
        with self.transaction() as db:
            return [dict(row) for row in db.execute(
                "SELECT id,owner,workspace,provider,grant_until,active,attached,salt='revoked' AS revoked "
                "FROM links WHERE owner IS NOT NULL AND (? OR salt!='revoked')", (include_revoked,))]

    def grant(self, sid, provider):
        if provider not in PROVIDERS:
            raise ValueError("Vælg en udbyder.")
        with self.transaction() as db:
            changed = db.execute("UPDATE links SET provider=?,grant_until=? WHERE id=? AND owner IS NOT NULL AND salt!='revoked'",
                                 (provider, self.now() + 120, identifier(sid)))
            if not changed.rowcount:
                raise ValueError("Denne parring er ikke længere aktiv.")

    def take(self, sid, provider, read_key=credential):
        if provider not in PROVIDERS:
            raise ValueError
        with self.transaction() as db:
            row = db.execute("UPDATE links SET provider=NULL,grant_until=NULL WHERE id=? AND provider=? AND grant_until>=?",
                             (sid, provider, self.now()))
            if row.rowcount != 1:
                raise ValueError("Godkend først denne overførsel i FadedAI på PC’en.")
        return read_key(provider)

    def revoke(self, sid):
        with self.transaction() as db:
            db.execute("DELETE FROM links WHERE id IN (SELECT invitation FROM renewals WHERE previous=?)",
                       (identifier(sid),))
            db.execute("UPDATE links SET salt='revoked',provider=NULL,grant_until=NULL WHERE id=?", (identifier(sid),))

    def open(self, sid, encoded):
        from cryptography.exceptions import InvalidTag
        sid = identifier(sid)
        packet = base64.b64decode(encoded, validate=True)
        if not 30 <= len(packet) <= 64 * 1024:
            raise ValueError
        with self.transaction() as db:
            row = db.execute("SELECT * FROM links WHERE id=?", (sid,)).fetchone()
            if row is None:
                raise ValueError
            key = (hashlib.sha256(("lab-key/" + self.short_token(row["salt"])).encode()).digest()
                   if row["owner"] is None else self._key(sid, row["salt"]))
            try:
                raw = cipher(key).decrypt(packet[:12], packet[12:], ("request/" + sid).encode())
                data = json.loads(raw)
                if (not isinstance(data, dict) or type(data.get("timestamp")) is not int or
                        abs(data["timestamp"] - self.now()) > 90 or not isinstance(data.get("action"), str)):
                    raise ValueError
                owner = identifier(data.get("owner"))
                db.execute("INSERT INTO seen VALUES (?,?)", (packet[:12].hex(), self.now() + 200))
            except (InvalidTag, sqlite3.IntegrityError, RecursionError) as exc:
                raise ValueError from exc
            reply = ("response/" + sid + "/" + packet[:12].hex(), key)
            if row["owner"] is None:
                if data["action"] != "pair" or row["expires"] < self.now():
                    raise ValueError
                # A captured QR cannot subsequently be used as the session credential.
                fresh, salt = str(uuid4()), secrets.token_hex(32)
                renewal = db.execute("SELECT previous FROM renewals WHERE invitation=?", (sid,)).fetchone()
                if renewal:
                    changed = db.execute("""UPDATE links SET id=?,salt=?,provider=NULL,grant_until=NULL
                                            WHERE id=? AND owner=?""", (fresh, salt, renewal[0], owner))
                    if changed.rowcount != 1:
                        raise ValueError
                    db.execute("DELETE FROM links WHERE id=?", (sid,))
                    db.execute("DELETE FROM renewals WHERE invitation=?", (sid,))
                else:
                    if row["attached"] and owner[:8] != row["expected"]:
                        raise ValueError
                    if db.execute("SELECT 1 FROM links WHERE owner=?", (owner,)).fetchone():
                        raise ValueError
                    db.execute("UPDATE links SET id=?,salt=?,owner=?,workspace=?,expires=NULL,expected=NULL WHERE id=?",
                               (fresh, salt, owner, row["workspace"] if row["attached"] else str(uuid4()), sid))
                row = db.execute("SELECT * FROM links WHERE id=?", (fresh,)).fetchone()
                data = {"action": "pair", "id": fresh, "secret": base64.b64encode(self._key(fresh, salt)).decode()}
            elif row["owner"] != owner or data["action"] == "pair":
                raise ValueError
            return dict(row), data, reply
