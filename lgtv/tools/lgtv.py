#!/usr/bin/env python3
"""Minimal LG webOS (SSAP) client using only the standard library.

  python3 -I lgtv.py pair                      # one-time: accept the prompt on the TV
  python3 -I lgtv.py call <ssap uri> ['{json payload}']
  python3 -I lgtv.py sysget <category> <key> [<key>...]

The client key from pairing is stored in ./client-key (mode 600); it lets this Mac
control the TV, so keep it private (it is gitignored). TV address: LGTV_HOST=<tv-ip> (required).
"""
import base64, json, os, socket, ssl, struct, sys

HOST = os.environ.get("LGTV_HOST") or sys.exit("set LGTV_HOST=<tv-ip>")
KEY_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "client-key")

PERMISSIONS = [
    "LAUNCH", "LAUNCH_WEBAPP", "APP_TO_APP", "CLOSE", "TEST_OPEN", "TEST_PROTECTED",
    "CONTROL_AUDIO", "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK", "CONTROL_INPUT_MEDIA_PLAYBACK",
    "CONTROL_INPUT_TV", "CONTROL_POWER", "CONTROL_TV_SCREEN", "READ_APP_STATUS",
    "READ_CURRENT_CHANNEL", "READ_INPUT_DEVICE_LIST", "READ_NETWORK_STATE", "READ_RUNNING_APPS",
    "READ_TV_CHANNEL_LIST", "WRITE_NOTIFICATION_TOAST", "READ_POWER_STATE", "READ_COUNTRY_INFO",
    "READ_SETTINGS", "WRITE_SETTINGS", "CHECK_BLUETOOTH_DEVICE", "CONTROL_BLUETOOTH",
    "READ_TV_CURRENT_TIME", "CONTROL_TV_STANBY", "CONTROL_TIMER_INFO",
]


class WS:
    """Just enough RFC 6455 for SSAP: TLS, one text frame per message."""

    def __init__(self, host, port=3001):
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE  # the TV uses a self-signed certificate on the LAN
        raw = socket.create_connection((host, port), timeout=10)
        self.s = ctx.wrap_socket(raw, server_hostname=host)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET / HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\n"
                        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        resp = b""
        while b"\r\n\r\n" not in resp:
            chunk = self.s.recv(1024)
            if not chunk:
                raise ConnectionError("TV closed the connection during the handshake")
            resp += chunk
        if b" 101 " not in resp.split(b"\r\n", 1)[0]:
            raise ConnectionError(resp.split(b"\r\n", 1)[0].decode(errors="replace"))

    def send(self, obj):
        data = json.dumps(obj).encode()
        hdr = bytes([0x81])
        n = len(data)
        if n < 126:
            hdr += bytes([0x80 | n])
        elif n < 65536:
            hdr += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            hdr += bytes([0x80 | 127]) + struct.pack(">Q", n)
        mask = os.urandom(4)
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.s.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("connection closed")
            buf += chunk
        return buf

    def recv(self, timeout=10):
        self.s.settimeout(timeout)
        msg = b""
        while True:
            b0, b1 = self._read(2)
            n = b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            mask = self._read(4) if b1 & 0x80 else None
            payload = self._read(n)
            if mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            op = b0 & 0x0F
            if op == 0x8:
                raise ConnectionError("TV closed the connection")
            if op == 0x9:  # ping -> pong
                self.s.sendall(bytes([0x8A, 0x80 | len(payload)]) + b"\0\0\0\0" + payload)
                continue
            msg += payload
            if b0 & 0x80:
                return json.loads(msg)


def register(ws, prompt_timeout=90):
    key = open(KEY_FILE).read().strip() if os.path.exists(KEY_FILE) else None
    payload = {"forcePairing": False, "pairingType": "PROMPT",
               "manifest": {"manifestVersion": 1, "permissions": PERMISSIONS}}
    if key:
        payload["client-key"] = key
    ws.send({"type": "register", "id": "register_0", "payload": payload})
    while True:
        m = ws.recv(timeout=prompt_timeout)
        if m.get("type") == "response" and m.get("payload", {}).get("pairingType") == "PROMPT":
            print("Pairing prompt shown on the TV: accept it with the TV remote.", flush=True)
        elif m.get("type") == "registered":
            new = m["payload"]["client-key"]
            if new != key:
                fd = os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                with os.fdopen(fd, "w") as f:
                    f.write(new)
            return
        elif m.get("type") == "error":
            raise RuntimeError(m.get("error", m))


def call(ws, uri, payload=None, rid="req_1"):
    msg = {"type": "request", "id": rid, "uri": uri}
    if payload is not None:
        msg["payload"] = payload
    ws.send(msg)
    while True:
        m = ws.recv()
        if m.get("id") == rid:
            return m


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    ws = WS(HOST)
    cmd = sys.argv[1]
    if cmd == "pair":
        register(ws)
        print("paired; client key saved to", KEY_FILE)
        return 0
    register(ws, prompt_timeout=15)
    if cmd == "call":
        payload = json.loads(sys.argv[3]) if len(sys.argv) > 3 else None
        print(json.dumps(call(ws, sys.argv[2], payload), indent=1))
    elif cmd == "sysget":
        print(json.dumps(call(ws, "ssap://settings/getSystemSettings",
                              {"category": sys.argv[2], "keys": sys.argv[3:]}), indent=1))
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
