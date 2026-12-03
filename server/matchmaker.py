#!/usr/bin/env python3
"""Matchmaking server for Otakos Knight Duel.

* Lobbies are joined with 6-character codes. A lobby holds up to 10 people
  and up to 5 duels can run in it at the same time.
* Players in a lobby challenge each other; when a challenge is accepted the
  server introduces the two players so they can connect peer to peer.
* Peer-to-peer setup: each player registers over UDP, the server tells each
  side the other's public and LAN address, and the clients hole-punch.
  If that fails, the server relays the duel's packets over TCP instead.

Protocol: newline-delimited JSON over TCP (default port 24680) plus UDP
registration datagrams (default port 24681). Python 3.9+, standard library only.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import secrets
import time
from dataclasses import dataclass, field
from typing import Optional

PROTOCOL = 2  # 2: challenges and duels carry the pace ("tempo")
CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O or 1/I lookalikes
CODE_LENGTH = 6
MAX_MEMBERS = 10
MAX_DUELS = 5
MAX_FIRST_TO = 99
DEFAULT_TEMPO = 140  # pace in percent; must match DuelSim.DEFAULT_TEMPO / MIN / MAX
MIN_TEMPO = 70
MAX_TEMPO = 250
MAX_NAME = 16
MAX_LINE = 16 * 1024
MAX_RELAY_PAYLOAD = 4096
MAX_CLIENTS = 2000
MAX_WRITE_BUFFER = 1 << 20
CHALLENGE_TTL = 30.0

log = logging.getLogger("matchmaker")


@dataclass
class Duel:
    id: str
    lobby: "Lobby"
    players: list  # [Client, Client]; index = side
    first_to: int
    tempo: int
    tokens: list  # per side
    public: list = field(default_factory=lambda: [None, None])  # (ip, port)
    local: list = field(default_factory=lambda: [None, None])
    endpoints_sent: bool = False
    relay: bool = False

    def side_of(self, client: "Client") -> int:
        return self.players.index(client)

    def other(self, client: "Client") -> "Client":
        return self.players[1 - self.side_of(client)]


@dataclass
class Lobby:
    code: str
    members: dict = field(default_factory=dict)  # id -> Client
    duels: dict = field(default_factory=dict)  # id -> Duel


@dataclass
class Client:
    id: int
    writer: asyncio.StreamWriter
    name: str = "Knight"
    greeted: bool = False
    lobby: Optional[Lobby] = None
    duel: Optional[Duel] = None
    outgoing: Optional[tuple] = None  # (target_id, first_to, tempo, timestamp)

    @property
    def status(self) -> str:
        return "dueling" if self.duel else "idle"


def clean_name(raw) -> str:
    name = "".join(ch for ch in str(raw) if ch.isprintable()).strip()[:MAX_NAME]
    return name or "Knight"


class Matchmaker:
    def __init__(self, udp_port: int = 0, max_members: int = MAX_MEMBERS, max_duels: int = MAX_DUELS):
        self.udp_port = udp_port
        self.max_members = max_members
        self.max_duels = max_duels
        self.clients: dict[int, Client] = {}
        self.lobbies: dict[str, Lobby] = {}
        self.tokens: dict[str, tuple] = {}  # token -> (Duel, side)
        self._next_id = 1
        self.udp_transport: Optional[asyncio.DatagramTransport] = None

    # ------------------------------------------------------------------ TCP

    async def handle_client(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        if len(self.clients) >= MAX_CLIENTS:
            writer.close()
            return
        client = Client(id=self._next_id, writer=writer)
        self._next_id += 1
        self.clients[client.id] = client
        try:
            while True:
                try:
                    line = await reader.readline()
                except (ValueError, asyncio.LimitOverrunError):
                    break  # line too long
                if not line:
                    break
                try:
                    msg = json.loads(line)
                except (json.JSONDecodeError, UnicodeDecodeError):
                    self.error(client, "Malformed message")
                    continue
                if not isinstance(msg, dict) or not isinstance(msg.get("t"), str):
                    self.error(client, "Malformed message")
                    continue
                self.on_message(client, msg)
                if writer.is_closing():
                    break
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            self.drop(client, "disconnected")
            self.clients.pop(client.id, None)
            if not writer.is_closing():
                writer.close()

    def send(self, client: Client, msg: dict) -> None:
        w = client.writer
        if w.is_closing():
            return
        if w.transport.get_write_buffer_size() > MAX_WRITE_BUFFER:
            w.close()  # client is not reading; cut it loose
            return
        w.write((json.dumps(msg, separators=(",", ":")) + "\n").encode())

    def error(self, client: Client, text: str) -> None:
        self.send(client, {"t": "error", "msg": text})

    def on_message(self, c: Client, msg: dict) -> None:
        t = msg["t"]
        if t == "hello":
            if msg.get("ver") != PROTOCOL:
                self.error(c, "Game version mismatch: update the game or the server")
                c.writer.close()
                return
            c.name = clean_name(msg.get("name", ""))
            c.greeted = True
            self.send(c, {"t": "welcome", "id": c.id, "ver": PROTOCOL})
            return
        if t == "ping":
            self.send(c, {"t": "pong"})
            return
        if not c.greeted:
            self.error(c, "Say hello first")
            return
        handler = {
            "create": self.on_create,
            "join": self.on_join,
            "leave": self.on_leave,
            "challenge": self.on_challenge,
            "cancel": self.on_cancel,
            "respond": self.on_respond,
            "relay_request": self.on_relay_request,
            "relay": self.on_relay,
            "duel_end": self.on_duel_end,
        }.get(t)
        if handler is None:
            self.error(c, f"Unknown message type {t!r}")
            return
        handler(c, msg)

    # ---------------------------------------------------------------- lobby

    def new_code(self) -> str:
        while True:
            code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))
            if code not in self.lobbies:
                return code

    def on_create(self, c: Client, msg: dict) -> None:
        if c.lobby:
            self.error(c, "Already in a lobby")
            return
        lobby = Lobby(code=self.new_code())
        self.lobbies[lobby.code] = lobby
        lobby.members[c.id] = c
        c.lobby = lobby
        log.info("lobby %s created by %s", lobby.code, c.name)
        self.broadcast_lobby(lobby)

    def on_join(self, c: Client, msg: dict) -> None:
        if c.lobby:
            self.error(c, "Already in a lobby")
            return
        code = str(msg.get("code", "")).strip().upper()
        lobby = self.lobbies.get(code)
        if lobby is None:
            self.error(c, f"No lobby with code {code}" if code else "Enter a lobby code")
            return
        if len(lobby.members) >= self.max_members:
            self.error(c, f"Lobby {code} is full ({self.max_members}/{self.max_members})")
            return
        lobby.members[c.id] = c
        c.lobby = lobby
        self.broadcast_lobby(lobby)

    def on_leave(self, c: Client, msg: dict) -> None:
        if not c.lobby:
            return
        self.drop(c, "left")
        self.send(c, {"t": "left"})

    def drop(self, c: Client, reason: str) -> None:
        """Remove a client from its duel and lobby, notifying everyone affected."""
        if c.duel:
            self.end_duel(c.duel, c, reason)
        lobby = c.lobby
        if not lobby:
            return
        self.cancel_outgoing(c)
        # Challenges aimed at the leaver are void.
        for other in lobby.members.values():
            if other.outgoing and other.outgoing[0] == c.id:
                other.outgoing = None
                self.send(other, {"t": "declined", "by": c.id})
        lobby.members.pop(c.id, None)
        c.lobby = None
        if lobby.members:
            self.broadcast_lobby(lobby)
        else:
            self.lobbies.pop(lobby.code, None)
            log.info("lobby %s closed", lobby.code)

    def lobby_view(self, lobby: Lobby, viewer: Client) -> dict:
        return {
            "t": "lobby",
            "code": lobby.code,
            "you": viewer.id,
            "members": [
                {"id": m.id, "name": m.name, "status": m.status} for m in lobby.members.values()
            ],
            "duels": len(lobby.duels),
            "max_members": self.max_members,
            "max_duels": self.max_duels,
        }

    def broadcast_lobby(self, lobby: Lobby) -> None:
        for m in lobby.members.values():
            self.send(m, self.lobby_view(lobby, m))

    # ----------------------------------------------------------- challenges

    def on_challenge(self, c: Client, msg: dict) -> None:
        lobby = c.lobby
        if not lobby:
            self.error(c, "Join a lobby first")
            return
        if c.duel:
            self.error(c, "You are already in a duel")
            return
        try:
            target_id = int(msg.get("to"))
        except (TypeError, ValueError):
            self.error(c, "Pick someone to challenge")
            return
        target = lobby.members.get(target_id)
        if target is None or target is c:
            self.error(c, "That player is not in your lobby")
            return
        if target.duel:
            self.error(c, f"{target.name} is already dueling")
            return
        if len(lobby.duels) >= self.max_duels:
            self.error(c, f"All {self.max_duels} duel slots in this lobby are in use")
            return
        try:
            first_to = max(1, min(MAX_FIRST_TO, int(msg.get("first_to", 3))))
        except (TypeError, ValueError):
            first_to = 3
        try:
            tempo = max(MIN_TEMPO, min(MAX_TEMPO, int(msg.get("tempo", DEFAULT_TEMPO))))
        except (TypeError, ValueError):
            tempo = DEFAULT_TEMPO
        self.cancel_outgoing(c)
        c.outgoing = (target.id, first_to, tempo, time.monotonic())
        self.send(target, {"t": "challenge", "from": c.id, "name": c.name, "first_to": first_to, "tempo": tempo})
        self.send(c, {"t": "challenge_sent", "to": target.id, "name": target.name,
                      "first_to": first_to, "tempo": tempo})

    def cancel_outgoing(self, c: Client) -> None:
        if c.outgoing and c.lobby:
            target = c.lobby.members.get(c.outgoing[0])
            if target:
                self.send(target, {"t": "challenge_cancelled", "from": c.id})
        c.outgoing = None

    def on_cancel(self, c: Client, msg: dict) -> None:
        self.cancel_outgoing(c)

    def on_respond(self, c: Client, msg: dict) -> None:
        lobby = c.lobby
        if not lobby:
            return
        try:
            challenger = lobby.members.get(int(msg.get("from")))
        except (TypeError, ValueError):
            challenger = None
        if (
            challenger is None
            or not challenger.outgoing
            or challenger.outgoing[0] != c.id
            or time.monotonic() - challenger.outgoing[3] > CHALLENGE_TTL
        ):
            self.error(c, "That challenge is no longer open")
            return
        first_to, tempo = challenger.outgoing[1], challenger.outgoing[2]
        challenger.outgoing = None
        if not msg.get("accept"):
            self.send(challenger, {"t": "declined", "by": c.id, "name": c.name})
            return
        if c.duel or challenger.duel:
            self.error(c, "One of you is already dueling")
            return
        if len(lobby.duels) >= self.max_duels:
            self.error(c, f"All {self.max_duels} duel slots in this lobby are in use")
            self.send(challenger, {"t": "declined", "by": c.id, "name": c.name})
            return
        self.cancel_outgoing(c)
        self.start_duel(lobby, challenger, c, first_to, tempo)

    # ---------------------------------------------------------------- duels

    def start_duel(self, lobby: Lobby, p0: Client, p1: Client, first_to: int, tempo: int = DEFAULT_TEMPO) -> None:
        duel = Duel(
            id=secrets.token_hex(6),
            lobby=lobby,
            players=[p0, p1],
            first_to=first_to,
            tempo=tempo,
            tokens=[secrets.token_hex(12), secrets.token_hex(12)],
        )
        lobby.duels[duel.id] = duel
        for side, p in enumerate(duel.players):
            p.duel = duel
            self.tokens[duel.tokens[side]] = (duel, side)
            self.send(p, {
                "t": "duel_start",
                "duel": duel.id,
                "side": side,
                "opponent": duel.players[1 - side].name,
                "first_to": first_to,
                "tempo": tempo,
                "token": duel.tokens[side],
                "udp_port": self.udp_port,
            })
        log.info("duel %s in %s: %s vs %s (first to %d, pace %d%%)", duel.id, lobby.code, p0.name, p1.name,
                 first_to, tempo)
        self.broadcast_lobby(lobby)

    def end_duel(self, duel: Duel, by: Optional[Client], reason: str) -> None:
        for side, p in enumerate(duel.players):
            self.tokens.pop(duel.tokens[side], None)
            p.duel = None
            if p is not by:
                self.send(p, {"t": "duel_ended", "duel": duel.id, "reason": reason})
        duel.lobby.duels.pop(duel.id, None)
        self.broadcast_lobby(duel.lobby)

    def own_duel(self, c: Client, msg: dict) -> Optional[Duel]:
        duel = c.duel
        if duel is None or str(msg.get("duel", "")) != duel.id:
            return None
        return duel

    def on_duel_end(self, c: Client, msg: dict) -> None:
        duel = self.own_duel(c, msg)
        if duel:
            self.end_duel(duel, c, "left")

    def on_relay_request(self, c: Client, msg: dict) -> None:
        duel = self.own_duel(c, msg)
        if duel is None:
            return
        if not duel.relay:
            duel.relay = True
            for p in duel.players:
                self.send(p, {"t": "relay_on", "duel": duel.id})

    def on_relay(self, c: Client, msg: dict) -> None:
        duel = self.own_duel(c, msg)
        data = msg.get("d")
        if duel is None or not duel.relay or not isinstance(data, str) or len(data) > MAX_RELAY_PAYLOAD:
            return
        self.send(duel.other(c), {"t": "relay", "duel": duel.id, "d": data})

    # ------------------------------------------------------------------ UDP

    def on_datagram(self, data: bytes, addr: tuple) -> None:
        """KDREG|token|lan_ip|lan_port -> remember this side's endpoints."""
        try:
            parts = data.decode("ascii").split("|")
        except UnicodeDecodeError:
            return
        if len(parts) != 4 or parts[0] != "KDREG":
            return
        entry = self.tokens.get(parts[1])
        if entry is None:
            return
        duel, side = entry
        duel.public[side] = (addr[0], addr[1])
        try:
            lan = (parts[2], int(parts[3])) if parts[2] else None
        except ValueError:
            lan = None
        duel.local[side] = lan
        if self.udp_transport:
            self.udp_transport.sendto(b"KDREGOK", addr)
        if duel.public[0] and duel.public[1] and not duel.endpoints_sent:
            duel.endpoints_sent = True
            for s, p in enumerate(duel.players):
                o = 1 - s
                self.send(p, {
                    "t": "peer_endpoints",
                    "duel": duel.id,
                    "public": list(duel.public[o]),
                    "local": list(duel.local[o]) if duel.local[o] else [],
                })


class _UdpProtocol(asyncio.DatagramProtocol):
    def __init__(self, mm: Matchmaker):
        self.mm = mm

    def connection_made(self, transport):
        self.mm.udp_transport = transport

    def datagram_received(self, data, addr):
        self.mm.on_datagram(data, addr)


async def start(host: str, port: int, udp_port: int, **kwargs):
    """Start the server. Returns (matchmaker, tcp_server, udp_transport)."""
    loop = asyncio.get_running_loop()
    mm = Matchmaker(udp_port=udp_port, **kwargs)
    udp_transport, _ = await loop.create_datagram_endpoint(lambda: _UdpProtocol(mm), local_addr=(host, udp_port))
    mm.udp_port = udp_transport.get_extra_info("sockname")[1]
    tcp = await asyncio.start_server(mm.handle_client, host, port, limit=MAX_LINE)
    return mm, tcp, udp_transport


async def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default="0.0.0.0", help="address to listen on (default: all)")
    ap.add_argument("--port", type=int, default=24680, help="TCP port for clients (default 24680)")
    ap.add_argument("--udp-port", type=int, default=24681, help="UDP port for hole punching (default 24681)")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()
    logging.basicConfig(level=logging.INFO if args.verbose else logging.WARNING,
                        format="%(asctime)s %(levelname)s %(message)s")
    mm, tcp, udp = await start(args.host, args.port, args.udp_port)
    print(f"Matchmaker listening on {args.host}: TCP {args.port}, UDP {mm.udp_port}", flush=True)
    async with tcp:
        await tcp.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
