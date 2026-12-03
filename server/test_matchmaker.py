"""Tests for the matchmaking server: python3 -m unittest discover -s server"""

import asyncio
import json
import os
import socket
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import matchmaker  # noqa: E402


class TestClient:
    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.id = None

    @classmethod
    async def connect(cls, port, name="Knight", hello=True):
        r, w = await asyncio.open_connection("127.0.0.1", port)
        c = cls(r, w)
        if hello:
            c.send({"t": "hello", "name": name, "ver": matchmaker.PROTOCOL})
            c.id = (await c.expect("welcome"))["id"]
        return c

    def send(self, msg):
        self.writer.write((json.dumps(msg) + "\n").encode())

    async def recv(self, timeout=2.0):
        line = await asyncio.wait_for(self.reader.readline(), timeout)
        if not line:
            raise ConnectionError("closed")
        return json.loads(line)

    async def expect(self, kind, timeout=2.0):
        """Read messages until one of type `kind` arrives (others are skipped)."""
        loop = asyncio.get_running_loop()
        deadline = loop.time() + timeout
        while True:
            msg = await self.recv(max(0.01, deadline - loop.time()))
            if msg["t"] == kind:
                return msg

    async def nothing(self, kind, wait=0.3):
        """Assert no message of type `kind` arrives within `wait` seconds."""
        try:
            while True:
                msg = await self.recv(wait)
                if msg["t"] == kind:
                    raise AssertionError(f"unexpected {kind}: {msg}")
        except asyncio.TimeoutError:
            pass

    async def close(self):
        self.writer.close()
        try:
            await self.writer.wait_closed()
        except ConnectionError:
            pass


class MatchmakerTests(unittest.IsolatedAsyncioTestCase):
    max_members = matchmaker.MAX_MEMBERS
    max_duels = matchmaker.MAX_DUELS

    def test_default_limits(self):
        self.assertEqual((matchmaker.MAX_MEMBERS, matchmaker.MAX_DUELS, matchmaker.CODE_LENGTH), (10, 5, 6))

    async def asyncSetUp(self):
        self.mm, self.tcp, self.udp = await matchmaker.start(
            "127.0.0.1", 0, 0, max_members=self.max_members, max_duels=self.max_duels)
        self.port = self.tcp.sockets[0].getsockname()[1]
        self.clients = []

    async def asyncTearDown(self):
        for c in self.clients:
            await c.close()
        self.tcp.close()
        await self.tcp.wait_closed()
        self.udp.close()

    async def client(self, name="Knight"):
        c = await TestClient.connect(self.port, name)
        self.clients.append(c)
        return c

    async def lobby_of(self, n):
        """Host + (n-1) joiners in one lobby. Returns (code, [clients])."""
        host = await self.client("P0")
        host.send({"t": "create"})
        code = (await host.expect("lobby"))["code"]
        members = [host]
        for i in range(1, n):
            c = await self.client(f"P{i}")
            c.send({"t": "join", "code": code})
            await c.expect("lobby")
            members.append(c)
        return code, members

    async def duel(self, a, b, first_to=3, tempo=None):
        msg = {"t": "challenge", "to": b.id, "first_to": first_to}
        if tempo is not None:
            msg["tempo"] = tempo
        a.send(msg)
        ch = await b.expect("challenge")
        b.send({"t": "respond", "from": ch["from"], "accept": True})
        return await a.expect("duel_start"), await b.expect("duel_start")

    # ---------------------------------------------------------------- tests

    async def test_create_gives_six_character_code(self):
        c = await self.client()
        c.send({"t": "create"})
        msg = await c.expect("lobby")
        self.assertEqual(len(msg["code"]), 6)
        self.assertTrue(all(ch in matchmaker.CODE_ALPHABET for ch in msg["code"]))
        self.assertEqual([m["id"] for m in msg["members"]], [c.id])
        self.assertEqual((msg["max_members"], msg["max_duels"]), (self.max_members, self.max_duels))

    async def test_join_is_case_insensitive_and_broadcasts(self):
        host = await self.client("Host")
        host.send({"t": "create"})
        code = (await host.expect("lobby"))["code"]
        guest = await self.client("Guest")
        guest.send({"t": "join", "code": " " + code.lower() + " "})
        msg = await guest.expect("lobby")
        self.assertEqual(msg["code"], code)
        update = await host.expect("lobby")
        self.assertEqual(sorted(m["name"] for m in update["members"]), ["Guest", "Host"])

    async def test_unknown_code(self):
        c = await self.client()
        c.send({"t": "join", "code": "ZZZZZZ"})
        self.assertIn("No lobby", (await c.expect("error"))["msg"])

    async def test_lobby_holds_ten(self):
        code, members = await self.lobby_of(10)
        extra = await self.client("Eleventh")
        extra.send({"t": "join", "code": code})
        self.assertIn("full", (await extra.expect("error"))["msg"])

    async def test_five_duels_at_once(self):
        code, m = await self.lobby_of(10)
        for i in range(0, 10, 2):
            await self.duel(m[i], m[i + 1])
        lobby = self.mm.lobbies[code]
        self.assertEqual(len(lobby.duels), 5)
        self.assertTrue(all(c.status == "dueling" for c in lobby.members.values()))

    async def test_challenge_accept_starts_duel(self):
        _, (a, b) = await self.lobby_of(2)
        sa, sb = await self.duel(a, b, first_to=7)
        self.assertEqual((sa["side"], sb["side"]), (0, 1))
        self.assertEqual(sa["duel"], sb["duel"])
        self.assertEqual((sa["first_to"], sb["first_to"]), (7, 7))
        self.assertEqual((sa["opponent"], sb["opponent"]), ("P1", "P0"))
        self.assertNotEqual(sa["token"], sb["token"])
        self.assertEqual(sa["udp_port"], self.mm.udp_port)
        statuses = {m["id"]: m["status"] for m in (await a.expect("lobby"))["members"]}
        self.assertEqual(statuses, {a.id: "dueling", b.id: "dueling"})

    async def test_first_to_is_clamped(self):
        _, (a, b) = await self.lobby_of(2)
        sa, _ = await self.duel(a, b, first_to=500)
        self.assertEqual(sa["first_to"], 99)

    async def test_tempo_is_passed_on_and_clamped(self):
        _, (a, b) = await self.lobby_of(2)
        a.send({"t": "challenge", "to": b.id, "first_to": 3, "tempo": 9999})
        self.assertEqual((await b.expect("challenge"))["tempo"], matchmaker.MAX_TEMPO)
        a.send({"t": "challenge", "to": b.id, "first_to": 3})   # no tempo: the default
        await b.expect("challenge_cancelled")
        self.assertEqual((await b.expect("challenge"))["tempo"], matchmaker.DEFAULT_TEMPO)
        sa, sb = await self.duel(a, b, tempo=180)
        self.assertEqual((sa["tempo"], sb["tempo"]), (180, 180))

    async def test_decline(self):
        _, (a, b) = await self.lobby_of(2)
        a.send({"t": "challenge", "to": b.id, "first_to": 3})
        await b.expect("challenge")
        b.send({"t": "respond", "from": a.id, "accept": False})
        self.assertEqual((await a.expect("declined"))["by"], b.id)
        b.send({"t": "respond", "from": a.id, "accept": True})
        await b.expect("error")  # already answered

    async def test_cannot_challenge_someone_dueling(self):
        _, (a, b, c) = await self.lobby_of(3)
        await self.duel(a, b)
        c.send({"t": "challenge", "to": a.id})
        self.assertIn("already dueling", (await c.expect("error"))["msg"])

    async def test_udp_registration_exchanges_endpoints(self):
        _, (a, b) = await self.lobby_of(2)
        sa, sb = await self.duel(a, b)
        loop = asyncio.get_running_loop()
        socks = []
        for start, lan_port in ((sa, 5000), (sb, 5001)):
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.bind(("127.0.0.1", 0))
            s.setblocking(False)
            socks.append(s)
            s.sendto(f"KDREG|{start['token']}|192.168.1.5|{lan_port}".encode(), ("127.0.0.1", self.mm.udp_port))
        try:
            reply = await asyncio.wait_for(loop.sock_recv(socks[0], 64), 2)
            self.assertEqual(reply, b"KDREGOK")
            pa = await a.expect("peer_endpoints")
            pb = await b.expect("peer_endpoints")
            self.assertEqual(pa["public"], ["127.0.0.1", socks[1].getsockname()[1]])
            self.assertEqual(pb["public"], ["127.0.0.1", socks[0].getsockname()[1]])
            self.assertEqual(pa["local"], ["192.168.1.5", 5001])
            self.assertEqual(pb["local"], ["192.168.1.5", 5000])
        finally:
            for s in socks:
                s.close()

    async def test_bad_udp_token_is_ignored(self):
        _, (a, b) = await self.lobby_of(2)
        await self.duel(a, b)
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.sendto(b"KDREG|nottoken|1.2.3.4|5", ("127.0.0.1", self.mm.udp_port))
        s.close()
        await a.nothing("peer_endpoints")

    async def test_relay(self):
        _, (a, b, c) = await self.lobby_of(3)
        sa, _ = await self.duel(a, b)
        duel = sa["duel"]
        a.send({"t": "relay", "duel": duel, "d": "AAAA"})
        await b.nothing("relay")  # relay not switched on yet
        b.send({"t": "relay_request", "duel": duel})
        await a.expect("relay_on")
        await b.expect("relay_on")
        a.send({"t": "relay", "duel": duel, "d": "AQID"})
        msg = await b.expect("relay")
        self.assertEqual((msg["duel"], msg["d"]), (duel, "AQID"))
        c.send({"t": "relay", "duel": duel, "d": "AQID"})  # outsiders cannot inject
        await a.nothing("relay")
        await b.nothing("relay")

    async def test_duel_end_frees_both(self):
        _, (a, b) = await self.lobby_of(2)
        sa, _ = await self.duel(a, b)
        a.send({"t": "duel_end", "duel": sa["duel"]})
        ended = await b.expect("duel_ended")
        self.assertEqual(ended["reason"], "left")
        lobby = await b.expect("lobby")
        self.assertEqual({m["status"] for m in lobby["members"]}, {"idle"})
        self.assertEqual(lobby["duels"], 0)

    async def test_disconnect_ends_duel_and_leaves_lobby(self):
        code, (a, b) = await self.lobby_of(2)
        await self.duel(a, b)
        await a.close()
        self.clients.remove(a)
        self.assertEqual((await b.expect("duel_ended"))["reason"], "disconnected")
        msg = await b.expect("lobby")
        while len(msg["members"]) != 1:
            msg = await b.expect("lobby")
        self.assertEqual(msg["members"][0]["id"], b.id)

    async def test_empty_lobby_is_removed(self):
        code, (a,) = await self.lobby_of(1)
        a.send({"t": "leave"})
        await a.expect("left")
        self.assertNotIn(code, self.mm.lobbies)

    async def test_version_mismatch_rejected(self):
        c = await TestClient.connect(self.port, hello=False)
        self.clients.append(c)
        c.send({"t": "hello", "name": "Old", "ver": 0})
        self.assertIn("version", (await c.expect("error"))["msg"])

    async def test_must_hello_first(self):
        c = await TestClient.connect(self.port, hello=False)
        self.clients.append(c)
        c.send({"t": "create"})
        self.assertIn("hello", (await c.expect("error"))["msg"])

    async def test_malformed_input_survives(self):
        c = await self.client()
        c.writer.write(b"this is not json\n")
        await c.expect("error")
        c.send([1, 2, 3])
        await c.expect("error")
        c.send({"t": "ping"})
        await c.expect("pong")

    async def test_name_is_sanitised(self):
        c = await self.client("  \x00Very long knight name indeed  ")
        c.send({"t": "create"})
        name = (await c.expect("lobby"))["members"][0]["name"]
        self.assertEqual(name, "Very long knight")


class DuelLimitTests(MatchmakerTests):
    """Same suite with a 1-duel limit to prove the cap is enforced."""
    max_duels = 1

    async def test_five_duels_at_once(self):  # replaced: cap is 1 here
        _, (a, b, c, d) = await self.lobby_of(4)
        await self.duel(a, b)
        c.send({"t": "challenge", "to": d.id})
        self.assertIn("duel slots", (await c.expect("error"))["msg"])


if __name__ == "__main__":
    unittest.main()
