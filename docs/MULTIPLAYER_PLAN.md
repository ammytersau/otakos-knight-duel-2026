# Online multiplayer: design (implemented)

Goal: two players duel over the internet and it feels as responsive as playing
the AI, because blocks and parries depend on 0.3 s timings. This document was
the plan and now describes what is built. All phases below are done.

## Model: inputs only, deterministic simulation, rollback

* `DuelSim` (`scripts/sim/`) owns all game rules. It is stepped exactly 60
  times per second with one 16-bit input per player (`InputBits`: move
  direction, selected guard, held buttons). It uses integers only (frames,
  HP, stamina x10), so every machine computes identical results.
* The two players' inputs are applied in an order that alternates each frame.
  When two actions resolve on the same frame, both read the state from the
  start of the frame and their effects are applied afterwards. This makes
  trades fair, so neither side wins just by being processed first.
* State save/load is a flat `PackedInt64Array` (~75 numbers). The checksum is
  32-bit FNV-1a over it.
* Combat text is a sim *event*. After a rollback the same events are produced
  again, so the view shows each (frame, fighter, text) once.

`RollbackSession` (`scripts/net/rollback_session.gd`), GGPO-style:

| Setting | Value | Why |
|---|---|---|
| Input delay | 2 frames | hides ~33 ms of latency with no rollback at all |
| Max prediction | 8 frames | caps a rollback at 8 re-simulated frames; stall beyond |
| Redundancy | every packet carries all un-acked inputs (up to 32) | loss and reordering need no resends |
| Time sync | the peer that is ahead skips a frame now and then | keeps rollbacks small and even |
| Desync check | checksum of a confirmed frame every 30 frames | reported on screen, never silent |
| Disconnect | 5 s without packets, or an explicit quit packet | |

Prediction is "same input as the last confirmed one". When the real input
differs, the session loads the saved state for that frame and re-simulates
to the present within the same tick.

## Connecting

Three transports implement `NetTransport` (`send(bytes)`, `poll()`):

1. **UDP, hole punched** (lobby default). On `duel_start` each game sends
   `KDREG|token|lan_ip|lan_port` to the server's UDP port. The server records
   the public address it saw and sends both players each other's public and
   LAN endpoints over TCP. Both then send `KDPUNCH` to both candidates. The
   first endpoint that answers (`KDACK`) becomes the link. This handles typical
   home NATs and same-LAN players.
2. **Server relay** (fallback). If punching hasn't succeeded within 6 s,
   either side sends `relay_request` and the server tells both sides to
   switch. Packets then travel base64-encoded inside the lobby TCP connection.
   This always works but adds latency.
3. **Direct IP.** The host binds a UDP port (default 24690). The joiner sends
   `KDHELLO|protocol` until the host answers `KDWELCOME|protocol|first_to`.
   The host plays side 0.

## Matchmaking server (`server/matchmaker.py`)

Python 3 standard library only (asyncio). TCP 24680 carries newline-delimited
JSON. UDP 24681 is only for endpoint discovery.

* Lobby codes are 6 characters from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`, which
  leaves out look-alikes (0/O, 1/I). Codes are case-insensitive when joining.
* A lobby holds at most **10 members** and **5 simultaneous duels**. Empty
  lobbies are deleted.
* Challenge flow: `challenge` -> `challenge` (to target) -> `respond` ->
  `duel_start` to both (side, opponent, first_to, per-player UDP token).
  Challenges expire after 30 s. Players already dueling can't be challenged.
* A duel ends when either player sends `duel_end`, leaves or disconnects.
  Both players go back to idle in the lobby.
* Names are sanitised. Malformed messages get an `error` reply and don't drop
  the connection. Clients must say `hello` with the right protocol version
  first.

Message list: see the top of `matchmaker.py`.

## Testing

* `server/test_matchmaker.py`: 40 tests, including the 10-member and 5-duel
  caps, relay isolation (outsiders can't inject packets) and UDP endpoint
  exchange.
* `godot --headless -- --run-tests`: determinism over 6000 frames of random play,
  save/load/re-simulate, match flow, a forced desync being detected, and
  rollback sessions over an in-memory link with latency, jitter, 20% loss and
  uneven tick rates. Both peers' confirmed states must equal a plain replay of
  the same inputs.
* `ci/net_test.sh`: real headless game instances play each other through
  the server (punch and forced relay) and by direct IP. Each one must run 1500
  frames with matching checksums.

## Known limits / next steps

* Symmetric NATs (some mobile and corporate networks) can't be punched, so
  they use the relay.
* The relay runs over TCP, so a lost packet delays everything behind it. A UDP
  relay would be smoother.
* No spectators, no ranked matchmaking, no reconnect after a drop.
