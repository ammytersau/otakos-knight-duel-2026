# Plan: online peer-to-peer multiplayer

Goal: two players duel over the internet with no game server in the middle.
It should feel as responsive as playing the AI, because blocks and parries
depend on 0.3 s timings.

## Approach

**Send only inputs. Both machines run the same deterministic simulation.**
A duel has just two fighters and a few dozen state fields, so this is the
standard fighting-game model and it fits well:

* Each frame, each peer sends its own input (a few bytes).
* Both peers step the identical simulation with both inputs, frame by frame.
* Nobody sends positions or HP. If both simulations stay identical, both
  screens agree.

We get there in two stages:

1. **Delay-based lockstep.** Each local input is applied N frames in the
   future, and a peer waits until it has the other player's input for a frame
   before stepping. This is simple and correct, but it adds input lag of about
   half the ping and stutters when packets are late.
2. **Rollback (GGPO-style).** A peer never waits. When the remote input is
   missing it predicts "same as last frame". When the real input arrives and
   differs, it restores the saved state for that frame and re-simulates up to
   now. Local input stays instant. Rollback is cheap here because a snapshot is
   only two fighters.

## What has to change in the current code

| Today | Needed | Why |
|---|---|---|
| `step(delta)` driven by `_process` with variable `delta` | Fixed 60 Hz tick (`_physics_process`, or an accumulator) | Both peers must run identical frames |
| Timers are float seconds (`state_time`, `iframes`, …) | Integer frame counters (0.3 s = 18 frames) | Removes float drift and makes snapshots exact |
| Stamina and HP are floats | Integers (stamina ×10 if finer steps are needed) | Same reason |
| `Game` reads `Input` directly for the player | Per-frame `InputFrame` (move dir, guard, button bits) per player | The simulation must depend only on inputs |
| Combat text and slash effects are spawned inside the simulation | Simulation emits events; a separate layer draws them | With rollback, frames are re-simulated and effects would spawn twice |
| `is_player` decides which way indicators are mirrored | `local_viewer` flag, used only for drawing | Each client mirrors the *other* player's guard |
| The fighter ticked first resolves first | Two phases: collect all impacts for a frame, then apply them | Simultaneous guard breaks or trades shouldn't favour player 1 |
| `randf()` in the AI | AI disabled online; any sim randomness uses a seeded RNG | Determinism |

The visual movement smoothing (`position.move_toward`) already sits outside the
simulation's logic, so it can stay as it is.

## Transport

| Option | NAT traversal | Notes |
|---|---|---|
| `ENetMultiplayerPeer`, direct IP | None. The host forwards a UDP port | Easiest. Use it for LAN and early development |
| `WebRTCMultiplayerPeer` | STUN, plus TURN as a fallback | True P2P for most players. Needs a small signaling server to swap connection offers (a few dozen lines of WebSocket code), and TURN relay hosting for the minority behind strict NATs. Desktop builds need the webrtc-native GDExtension; Web exports have it built in |
| Steam networking (GodotSteam) | Handled by Steam relays | Best choice if the game ships on Steam. Also gives lobbies and invites |

**Recommendation:** ENet first (phases 1–3). Then WebRTC if the game stays
free and open, or Steam if it ships there. Keep the netcode behind a small
`Transport` interface (`send(bytes)`, `poll() -> packets`) so switching is a
local change.

**Packet design:** use unreliable, unordered packets rather than RPCs. Each
packet carries the sender's inputs for its last N unacknowledged frames, plus
the latest frame it has received from the other peer (the ack). Repeating
recent inputs covers packet loss without resends.

## Phases

Sizes are relative: S < M < L.

### Phase 0: deterministic core (M)
* Move all game rules into a `DuelSim` that has no nodes and no `Input`, and
  takes `step(inputs: [InputFrame, InputFrame])`.
* Convert timers and resources to integer frames and integers.
* Add `save_state() -> PackedByteArray`, `load_state()` and `checksum()`.
* Add an input recorder and replayer.
* **Done when:** a recorded match replays to the same checksum on every frame,
  and save → step k frames → load → step k frames gives the same checksum.
  Add both as headless tests in the existing GitHub Actions workflow.

### Phase 1: local versus (S)
* Two players on one machine, either two controllers or keyboard plus a
  controller.
* Proves the input abstraction and the per-viewer mirroring, and is a useful
  feature on its own.

### Phase 2: online lockstep over ENet (M)
* Host / Join screen (IP and port). Handshake checks the game version and a
  build hash, then assigns sides.
* Synchronised start: the host picks a start frame and both peers count down
  to it.
* Input delay is configurable (start with 3 frames).
* Every 30 frames the peers exchange checksums; on a mismatch, show
  "DESYNC" and write both input logs to disk.
* Handle timeouts and disconnects, and add a rematch button.

### Phase 3: rollback (L)
* Keep a ring buffer of the last ~10 frames of state and inputs.
* Predict missing remote input as a repeat of the last one, then roll back and
  re-simulate when the real input differs.
* Combat text and effects play only on the first simulation of a frame, and
  are cancelled if a rollback removes the event.
* Frame advantage sync: the peer that is ahead slows down slightly so neither
  side rolls back far.
* Show ping and rollback frames in a debug overlay.
* An off-the-shelf rollback addon for Godot could replace much of this phase,
  for example the community "Godot Rollback Netcode" addon. Check it supports
  the Godot 4 version in use before committing to it.

### Phase 4: internet play (M)
* WebRTC: signaling server, room codes ("join ABCD"), STUN, TURN fallback.
* Or Steam: lobbies, friend invites, Steam networking as the transport.

### Phase 5: polish (S–M)
* Reconnect grace period, replays saved from input logs, spectating (send
  inputs to a third peer), and a ranked/casual split if wanted.

## Testing

* **CI:** the Phase 0 determinism tests run on every push.
* **Locally:** run two instances (Godot: *Debug → Run Multiple Instances*)
  connected over localhost.
* **Bad networks:** simulate latency, jitter and loss with `tc netem` on Linux
  or *clumsy* on Windows. Targets: 150 ms ping, 5% loss, and play still feels
  fair.
* **Soak test:** two headless peers feeding random inputs to each other for
  thousands of frames, failing on any checksum mismatch.

## Risks

* **Float determinism across machines and OSes:** largely removed by using
  integer frames and resources. Avoid trig and `lerp` inside the simulation;
  they are fine in drawing code.
* **Cheating:** in P2P lockstep a peer can only send inputs, so it can't fake
  HP or positions. It could run an input bot (for example, a perfect reaction
  blocker). There is no full fix without a server; accept it for casual play.
* **Fairness on simultaneous actions:** fixed by the two-phase impact
  resolution in Phase 0.
* **Rollback visual glitches:** in a long rollback, a knight can visibly snap
  between tiles. The movement smoothing already softens this, and a frame
  advantage limit keeps rollbacks short.
