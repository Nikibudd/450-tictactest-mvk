#!/usr/bin/env python3
"""Spielt über die Web-Konsole (nginx → ttyd → Jar) eine Partie TicTacTest, wie ein Browser über den WebSocket.

Für die Abnahme auf staging und als End-to-End-Prüfung. Nur Standardbibliothek, damit es überall läuft.

usage: scripts/play-web-console.py <backend_url> [--input TEXT]
  ohne --input: setzt immer auf das erste freie Feld, bis die Partie zu Ende ist (Sieg oder Remis)
  --input TEXT: sendet TEXT als ersten Zug (z. B. "abc") und zeigt, was das Spiel daraus macht
Exit-Code 0, wenn die Partie mit einer Meldung des Spiels endet (Sieger, Remis oder erneute Frage nach dem Zug),
1 bei Absturz (Stacktrace) oder wenn keine Verbindung zustande kommt.
"""
import argparse
import base64
import json
import os
import re
import socket
import struct
import sys
from urllib.parse import urlparse

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
PROMPT = "(0-8)"


class WebSocket:
    def __init__(self, url, protocol):
        u = urlparse(url)
        self.sock = socket.create_connection((u.hostname, u.port or 80), timeout=20)
        key = base64.b64encode(os.urandom(16)).decode()
        request = (
            f"GET {u.path or '/'} HTTP/1.1\r\nHost: {u.netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: {protocol}\r\n\r\n"
        )
        self.sock.sendall(request.encode())
        response = b""
        while b"\r\n\r\n" not in response:
            chunk = self.sock.recv(1024)
            if not chunk:
                raise ConnectionError("Verbindung beim Handshake geschlossen")
            response += chunk
        head, self.buffer = response.split(b"\r\n\r\n", 1)
        if b" 101 " not in head.split(b"\r\n")[0]:
            raise ConnectionError(head.split(b"\r\n")[0].decode())

    def send(self, payload, opcode=2):
        mask = os.urandom(4)
        header = bytes([0x80 | opcode])
        n = len(payload)
        if n < 126:
            header += bytes([0x80 | n])
        elif n < 65536:
            header += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            header += bytes([0x80 | 127]) + struct.pack(">Q", n)
        self.sock.sendall(header + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def _read(self, n):
        while len(self.buffer) < n:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise EOFError
            self.buffer += chunk
        data, self.buffer = self.buffer[:n], self.buffer[n:]
        return data

    def recv(self):
        """Nächste Nutzlast; None, wenn der Server die Verbindung schliesst."""
        while True:
            b1, b2 = self._read(2)
            opcode, n = b1 & 0x0F, b2 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            payload = self._read(n)
            if opcode == 8:
                return None
            if opcode == 9:
                self.send(payload, opcode=10)
                continue
            if opcode in (0, 1, 2):
                return payload


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("backend_url")
    parser.add_argument("--input", help="erster Zug als Text, z. B. abc")
    args = parser.parse_args()

    ws_url = args.backend_url.rstrip("/").replace("http://", "ws://").replace("https://", "wss://") + "/ws"
    ws = WebSocket(ws_url, "tty")
    # ttyd: zuerst Anmeldung und Terminalgrösse, danach Eingaben mit dem Präfix "0"
    ws.send(json.dumps({"AuthToken": "", "columns": 100, "rows": 30}).encode())

    screen, moves, first = "", [], True
    try:
        while True:
            payload = ws.recv()
            if payload is None:
                break
            if payload[:1] != b"0":  # 1: Fenstertitel, 2: Einstellungen
                continue
            screen += ANSI.sub("", payload[1:].decode("utf-8", "replace"))
            if screen.rstrip().endswith(PROMPT + ":"):
                board = screen[screen.rfind("\n\n") + 1 if "\n\n" in screen else 0:]
                rows = [line.split() for line in board.splitlines() if re.fullmatch(r"\s*(\S\s+){2}\S\s*", line)]
                cells = [c for row in rows[-3:] for c in row]
                if first and args.input is not None:
                    move = args.input
                else:
                    move = next(c for c in cells if c.isdigit())
                first = False
                moves.append(move)
                screen += f" <{move}>\n"
                ws.send(b"0" + move.encode() + b"\r")
    except (EOFError, socket.timeout):
        pass

    print(screen)
    print("Züge:", " ".join(moves))
    if "Exception" in screen:
        print("ERGEBNIS: Absturz (Stacktrace in der Web-Konsole)")
        return 1
    if "winner is" in screen or "draw" in screen:
        print("ERGEBNIS: Partie regulär beendet:", re.findall(r"winner is: \w+|it's a draw!", screen)[-1])
        return 0
    if args.input is not None and screen.count(PROMPT) >= 2:
        print("ERGEBNIS: ungültige Eingabe abgefangen, das Spiel fragt erneut")
        return 0
    print("ERGEBNIS: kein Spielende erkannt")
    return 1


if __name__ == "__main__":
    sys.exit(main())
