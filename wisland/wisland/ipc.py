from __future__ import annotations

import hashlib
import hmac
import json
import os
import queue
import secrets
import socket
import threading
import traceback

from PySide6 import QtCore

from .core.config import DATA_DIR, ROOT


def command_server_name() -> str:
    digest = hashlib.sha256(str(ROOT).casefold().encode("utf-8")).hexdigest()[:20]
    return "wisland-" + digest


def _endpoint(name: str):
    return DATA_DIR / (name + ".json")


def send_command(command: str, name: str | None = None, timeout: int = 1200,
                 debug: bool = False) -> str | None:
    if not command or "\n" in command or "\r" in command:
        raise ValueError("A command is one non-empty line")
    seconds = max(0.05, timeout / 1000)
    try:
        endpoint = json.loads(_endpoint(name or command_server_name()).read_text(encoding="utf-8"))
        with socket.create_connection(("127.0.0.1", int(endpoint["port"])), timeout=seconds) as connection:
            connection.settimeout(seconds)
            request = json.dumps({"token": endpoint["token"], "command": command}) + "\n"
            connection.sendall(request.encode("utf-8"))
            payload = bytearray()
            while b"\n" not in payload and len(payload) <= 16384:
                chunk = connection.recv(4096)
                if not chunk:
                    break
                payload.extend(chunk)
        response = json.loads(bytes(payload).split(b"\n", 1)[0].decode("utf-8"))
        return response.get("response")
    except (OSError, ValueError, TypeError, KeyError, json.JSONDecodeError):
        if debug:
            raise
        return None


class CommandServer:
    def __init__(self, name, handler, parent=None):
        self._name = name
        self._handler = handler
        self._endpoint = _endpoint(name)
        self._pending = queue.Queue()
        self._listener = None
        self._thread = None
        self._token = ""
        self._running = False
        self._timer = QtCore.QTimer(parent)
        self._timer.timeout.connect(self._drain)

    def start(self) -> bool:
        try:
            self._listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self._listener.bind(("127.0.0.1", 0))
            self._listener.listen(8)
            self._listener.settimeout(0.2)
            self._token = secrets.token_hex(24)
            endpoint = {"port": self._listener.getsockname()[1], "token": self._token}
            temporary = self._endpoint.with_suffix(".tmp")
            temporary.write_text(json.dumps(endpoint), encoding="utf-8")
            os.replace(temporary, self._endpoint)
            self._running = True
            self._thread = threading.Thread(target=self._serve, name="wisland-ipc", daemon=True)
            self._thread.start()
            self._timer.start(30)
            return True
        except OSError:
            self.close()
            return False

    def close(self):
        self._running = False
        self._timer.stop()
        if self._listener is not None:
            try:
                self._listener.close()
            except OSError:
                pass
            self._listener = None
        if self._thread is not None and self._thread.is_alive():
            self._thread.join(0.4)
        self._thread = None
        try:
            self._endpoint.unlink()
        except OSError:
            pass
        while not self._pending.empty():
            connection, _ = self._pending.get_nowait()
            connection.close()

    def _serve(self):
        while self._running:
            try:
                connection, _ = self._listener.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            connection.settimeout(1.0)
            try:
                payload = bytearray()
                while b"\n" not in payload and len(payload) <= 16384:
                    chunk = connection.recv(4096)
                    if not chunk:
                        break
                    payload.extend(chunk)
                request = json.loads(bytes(payload).split(b"\n", 1)[0].decode("utf-8"))
                if not hmac.compare_digest(str(request.get("token", "")), self._token):
                    raise ValueError("Invalid local token")
                command = request.get("command")
                if not isinstance(command, str) or not command.strip():
                    raise ValueError("Missing command")
                self._pending.put((connection, command.strip()))
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                connection.close()

    def _drain(self):
        while True:
            try:
                connection, command = self._pending.get_nowait()
            except queue.Empty:
                return
            try:
                response = self._handler(command)
            except Exception:
                traceback.print_exc()
                response = "error"
            try:
                payload = json.dumps({"response": str(response)}) + "\n"
                connection.sendall(payload.encode("utf-8"))
            except OSError:
                pass
            finally:
                connection.close()