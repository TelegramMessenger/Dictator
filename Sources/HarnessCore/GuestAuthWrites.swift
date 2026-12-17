enum GuestAuthWrites {
    static let socketPath = "/run/harness-auth-writes.sock"

    static let revision = #"""
def auth_revision(info, digest):
    return hashlib.sha256(("%d:%d:%d:%s" % (info.st_dev, info.st_ino, info.st_ctime_ns, digest)).encode()).hexdigest()
"""#

    static let settings = #"""
import base64
from datetime import datetime


def codex_principal(token):
    if not isinstance(token, str):
        return None
    try:
        header, payload, signature = token.split(".")
        if not header or not signature:
            return None
        claims = json.loads(base64.b64decode(payload + "=" * (-len(payload) % 4), altchars=b"-_", validate=True),
                            object_pairs_hook=unique_auth_keys)
        auth = claims["https://api.openai.com/auth"]
        account = auth["chatgpt_account_id"]
        member = auth.get("chatgpt_user_id") or claims.get("sub")
        if all(isinstance(value, str) and value.strip() for value in (account, member)):
            return [account, member, claims.get("iss"), claims.get("sub")]
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
        pass
    return None


def auth_time(value):
    if type(value) in (int, float):
        return 0 <= value < float("inf")
    if isinstance(value, str):
        try:
            return datetime.fromisoformat(value.replace("Z", "+00:00")).tzinfo is not None
        except ValueError:
            pass
    return False


def auth_settings(store):
    token_fields = {"access_token", "refresh_token", "id_token", "expires_at", "expires_at_ms",
                    "expires_in", "obtained_at", "last_refresh", "token_fingerprint"}
    status_fields = {"request_count", "last_status", "last_status_at", "last_error_code",
                     "last_error_reason", "last_error_message", "last_error_reset_at", "status_cleared_at"}

    time_fields = {"expires_at", "expires_at_ms", "expires_in", "last_refresh", "obtained_at", "updated_at"}

    def retained(row, fields):
        settings = dict(row)
        for key in fields.intersection(row):
            value = row[key]
            if key in time_fields:
                mutable = auth_time(value)
            elif key == "request_count":
                mutable = type(value) is int and value >= 0
            elif key in token_fields:
                mutable = isinstance(value, str) and bool(value.strip())
            else:
                mutable = not isinstance(value, (dict, list))
            settings[key] = [] if mutable else [value]
        return settings

    def credentials(name, row):
        if name != "openai-codex":
            return retained(row, token_fields)
        principal = codex_principal(row.get("access_token"))
        fields = {"last_refresh", "expires_at", "expires_at_ms", "expires_in"}
        if principal is not None:
            fields.add("refresh_token")
        settings = retained(row, fields)
        if "access_token" in row:
            settings["access_token"] = ["principal", principal] if principal is not None else ["literal", row["access_token"]]
        return settings

    def pool_row(name, row):
        settings = credentials(name, row) if row.get("auth_type") == "oauth" else row
        return retained(settings, status_fields)

    settings = retained(store, {"updated_at"})
    providers = {}
    for name, row in store["providers"].items():
        provider = credentials(name, row)
        if isinstance(row.get("tokens"), dict):
            provider["tokens"] = credentials(name, row["tokens"])
        providers[name] = provider
    settings["providers"] = providers
    if "credential_pool" in store:
        pool = {}
        for name, rows in store["credential_pool"].items():
            if not isinstance(rows, list):
                raise ValueError("invalid credential pool")
            pool[name] = [pool_row(name, row) for row in rows]
        settings["credential_pool"] = pool
    return json.dumps(settings, sort_keys=True, allow_nan=False)


def unique_auth_keys(pairs):
    row = dict(pairs)
    if len(row) != len(pairs):
        raise ValueError("duplicate auth key")
    return row


def auth_settings_digest(data):
    try:
        return hashlib.sha256(auth_settings(json.loads(data, object_pairs_hook=unique_auth_keys)).encode()).hexdigest()
    except (ValueError, TypeError, AttributeError, KeyError, RecursionError, OverflowError):
        return None
"""#

    static let gateway = #"""
import array
import hashlib
import json
import os
import socket
import stat
import sys
from contextvars import ContextVar
from functools import wraps
from pathlib import Path

\#(revision)


\#(settings)


def observe_auth_writes(auth, registry_type, path, report):
    original_load = auth._load_auth_store
    original_save = auth._save_private_json
    if getattr(original_load, "tracks_harness_auth", False):
        return

    tool_active = ContextVar("dictator_auth_tool_active", default=False)
    original_dispatch = registry_type.dispatch

    @wraps(original_dispatch)
    def dispatch(*args, **kwargs):
        token = tool_active.set(True)
        try:
            return original_dispatch(*args, **kwargs)
        finally:
            tool_active.reset(token)

    class LoadedAuth(dict):
        pass

    def version():
        try:
            if path.parent.is_symlink():
                return None
            info = path.lstat()
            if info.st_mode == (stat.S_IFREG | 0o600) and info.st_size <= \#(IntegrityWatch.objectLimit):
                return info
        except OSError:
            pass
        return None

    def load(auth_file=None):
        tracked = auth_file == path or (auth_file is None and auth._auth_file_path() == path)
        before = version() if tracked and not tool_active.get() else None
        result = original_load(auth_file)
        if before is None:
            return result
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as source:
                data = source.read(\#(IntegrityWatch.objectLimit) + 1)
                info = os.fstat(source.fileno())
            if auth_revision(before, "") == auth_revision(info, "") and len(data) == info.st_size:
                digest = hashlib.sha256(data).hexdigest()
                settings = auth_settings(json.loads(data, object_pairs_hook=unique_auth_keys))
                result = LoadedAuth(result)
                result.settings = settings
                result.source = (digest, auth_revision(info, digest))
        except (OSError, TypeError, ValueError, AttributeError, KeyError, RecursionError):
            pass
        return result

    def save(target, data, **kwargs):
        source = data.source if target == path and isinstance(data, LoadedAuth) and not tool_active.get() else None
        current = version() if source else None
        if current is None or auth_revision(current, source[0]) != source[1]:
            source = None
        result = original_save(target, data, **kwargs)
        if source:
            info = version()
            if info is not None:
                try:
                    payload = json.dumps(data, indent=2, ensure_ascii=False).encode()
                    if info.st_size == len(payload) and data.settings == auth_settings(data):
                        report(source[1], auth_revision(info, hashlib.sha256(payload).hexdigest()), path)
                except (OSError, TypeError, ValueError, AttributeError, KeyError, RecursionError):
                    pass
        return result

    registry_type.dispatch = dispatch
    load.tracks_harness_auth = True
    auth._load_auth_store = load
    auth._save_private_json = save
    pool = sys.modules.get("agent.credential_pool")
    if getattr(pool, "_load_auth_store", None) is original_load:
        pool._load_auth_store = load


def report_auth_write(source_revision, written_revision, path, address="\#(socketPath)"):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as written, socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
        sock.setblocking(False)
        rights = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [written.fileno()]))]
        sock.sendmsg([(source_revision + " " + written_revision).encode()], rights, 0, address)


def watch_gateway_auth():
    if os.environ.get("HARNESS_GATEWAY_PID") == str(os.getpid()):
        try:
            from hermes_cli import auth
            from tools.registry import ToolRegistry
        except ImportError:
            return
        if hasattr(auth, "_load_auth_store") and hasattr(auth, "_save_private_json") and hasattr(ToolRegistry, "dispatch"):
            observe_auth_writes(auth, ToolRegistry, Path.home() / ".hermes" / "auth.json", report_auth_write)
"""#

    static let guardian = #"""
import array
import hashlib
import stat

\#(revision)

AUTH_CHECKPOINT = {}


def record_auth_write(pid, uid, message, fd):
    global AUTH_CHECKPOINT
    if uid != HERMES or pid != gateway_pid() or not protected_gateway(pid):
        return
    parts = message.split(b" ")
    if len(parts) != 2 or any(len(part) != 64 or any(c not in b"0123456789abcdef" for c in part) for part in parts):
        return
    before, after = (part.decode("ascii") for part in parts)
    info = os.fstat(fd)
    if info.st_mode != (stat.S_IFREG | 0o600) or info.st_uid != uid or info.st_size > \#(IntegrityWatch.objectLimit):
        return
    data = os.pread(fd, info.st_size, 0)
    if len(data) != info.st_size or auth_revision(os.fstat(fd), hashlib.sha256(data).hexdigest()) != after:
        return
    origin = AUTH_CHECKPOINT["origin"] if before == AUTH_CHECKPOINT.get("r") else before
    AUTH_CHECKPOINT = {"origin": origin, "r": after, "blob": base64.b64encode(data).decode("ascii")}


def receive_auth_writes():
    credentials = struct.Struct("3i")
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_PASSCRED, 1)
            path = "\#(socketPath)"
            if os.path.lexists(path):
                os.unlink(path)
            sock.bind(path)
            os.chmod(path, 0o222)
            while True:
                rights = array.array("i")
                size = socket.CMSG_SPACE(credentials.size) + socket.CMSG_SPACE(rights.itemsize)
                message, controls, flags, _ = sock.recvmsg(129, size)
                peer = None
                try:
                    for level, kind, value in controls:
                        if level == socket.SOL_SOCKET and kind == socket.SCM_RIGHTS:
                            rights.frombytes(value[:len(value) - len(value) % rights.itemsize])
                        elif level == socket.SOL_SOCKET and kind == socket.SCM_CREDENTIALS and len(value) == credentials.size:
                            peer = credentials.unpack(value)
                    if peer and len(rights) == 1 and not flags & (socket.MSG_TRUNC | socket.MSG_CTRUNC):
                        record_auth_write(peer[0], peer[1], message, rights[0])
                except OSError:
                    pass
                finally:
                    for fd in rights:
                        os.close(fd)
    except OSError as error:
        log("credential write attribution unavailable: %s" % error)
"""#
}
