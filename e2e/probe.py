"""Minimal RustDesk controller over direct IP access (plaintext, no key exchange).

Logs in with the permanent password, sends one elevation request and reports
what the peer answers. Credentials come from the environment, never argv.
"""
import argparse
import hashlib
import json
import os
import socket
import time

import message_pb2 as pb


def frame(data):
    n = len(data)
    if n <= 0x3F:
        head = (n << 2).to_bytes(1, "little")
    elif n <= 0x3FFF:
        head = ((n << 2) | 1).to_bytes(2, "little")
    elif n <= 0x3FFFFF:
        head = ((n << 2) | 2).to_bytes(3, "little")
    else:
        head = ((n << 2) | 3).to_bytes(4, "little")
    return head + data


class Conn:
    def __init__(self, port):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=10)
        self.buf = b""

    def _need(self, n, deadline):
        while len(self.buf) < n:
            left = deadline - time.time()
            if left <= 0:
                raise TimeoutError
            self.sock.settimeout(left)
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError("peer closed the connection")
            self.buf += chunk

    def recv(self, timeout):
        deadline = time.time() + timeout
        self._need(1, deadline)
        head_len = (self.buf[0] & 3) + 1
        self._need(head_len, deadline)
        n = int.from_bytes(self.buf[:head_len], "little") >> 2
        self._need(head_len + n, deadline)
        data = self.buf[head_len:head_len + n]
        self.buf = self.buf[head_len + n:]
        msg = pb.Message()
        msg.ParseFromString(data)
        return msg

    def send(self, msg):
        self.sock.sendall(frame(msg.SerializeToString()))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=21118)
    ap.add_argument("--mode", choices=["direct", "logon"], required=True)
    ap.add_argument("--wait", type=float, default=90)
    args = ap.parse_args()
    out = {"mode": args.mode, "events": []}

    def note(kind, value=""):
        out["events"].append({"t": round(time.time() - t0, 2), kind: value})

    t0 = time.time()
    conn = Conn(args.port)
    while True:
        msg = conn.recv(15)
        kind = msg.WhichOneof("union")
        if kind == "hash":
            break
        note("pre_login", kind)
    pw = os.environ["RD_PW"].encode()
    first = hashlib.sha256(pw + msg.hash.salt.encode()).digest()
    login = pb.Message()
    lr = login.login_request
    lr.username = "127.0.0.1"
    lr.password = hashlib.sha256(first + msg.hash.challenge.encode()).digest()
    lr.my_id = "e2eprobe"
    lr.my_name = "e2eprobe"
    lr.version = "1.5.4"
    lr.my_platform = "Windows"
    conn.send(login)

    deadline = time.time() + 30
    while True:
        msg = conn.recv(max(1, deadline - time.time()))
        kind = msg.WhichOneof("union")
        if kind == "login_response":
            if msg.login_response.WhichOneof("union") == "error":
                out["login"] = "error: " + msg.login_response.error
                print(json.dumps(out))
                return
            out["login"] = "ok"
            break
        if kind == "test_delay":
            conn.send(msg)
        elif kind == "message_box":
            note("message_box", msg.message_box.title + ": " + msg.message_box.text)

    req = pb.Message()
    if args.mode == "direct":
        req.misc.elevation_request.direct = True
    else:
        req.misc.elevation_request.logon.username = os.environ["BOB_USER"]
        req.misc.elevation_request.logon.password = os.environ["BOB_PW"]
    conn.send(req)
    note("sent", "elevation_request")

    deadline = time.time() + args.wait
    while time.time() < deadline:
        try:
            msg = conn.recv(deadline - time.time())
        except TimeoutError:
            break
        except EOFError as e:
            note("closed", str(e))
            break
        kind = msg.WhichOneof("union")
        if kind == "test_delay":
            conn.send(msg)
        elif kind == "misc":
            mk = msg.misc.WhichOneof("union")
            if mk == "elevation_response":
                out.setdefault("elevation_response", msg.misc.elevation_response)
                note("elevation_response", msg.misc.elevation_response)
            elif mk == "portable_service_running":
                note("portable_service_running", msg.misc.portable_service_running)
                if msg.misc.portable_service_running:
                    out["portable_service_running"] = True
                    break
        elif kind == "message_box":
            note("message_box", msg.message_box.title + ": " + msg.message_box.text)
    out.setdefault("portable_service_running", False)
    print(json.dumps(out))


if __name__ == "__main__":
    main()
