# otakos-knight-duel-2026

A top-down, tile-based duel built on a **three-direction guard system**
(left / top / right). Movement steps tile by tile like an RPG Maker map. Combat
runs in real time because blocks and parries depend on timing. Both players use
the same original two-handed longsword knight.

**Modes:** versus AI, training (the AI only defends), local versus (keyboard vs
controller), and **online** with rollback netcode: join a lobby with a
6-character code, or connect by direct IP.

All art is drawn in code, so there are no assets to import.
Open the folder in Godot 4.3 or newer and press **F5**.

**Prebuilt downloads:** grab the Windows or Linux zip from the
[Releases](../../releases) page. Builds are made by GitHub Actions
(`.github/workflows/build.yml`). Pushing a tag like `v0.2.0` builds
and publishes a new release.

## Controls

| Action | Keyboard / mouse | Controller (Xbox / PlayStation) |
|---|---|---|
| Move (8-way, grid) | W A S D | Left stick |
| Guard left / top / right | J / I / L (or arrows) | Right stick (closest side) |
| Light attack | U or Left Mouse | RB / R1 |
| Heavy attack | O or Right Mouse | RT / R2 |
| Guard break / counter a guard break | Space | X / Square |
| Dodge (i-frames) | Hold Shift, **then** press a direction (tap Shift = back-step) | Hold A / Cross, then push the left stick (tap A = back-step) |
| Feint (heavy only) | Q | B / Circle |
| Shoulder bash | E, or forward dodge + Heavy | Dodge toward the rival + RT / R2 |
| Throw (while holding a guard break) | a direction | Left stick |
| Training mode on/off (vs AI) | T | View / Back (Share) |
| Menu / leave the match | Esc | Start (Options) |
| Rematch (results screen) | Enter or Space | A / Cross |
| Leave (results screen) | Esc or Backspace | B / Circle |

In local versus, player 1 uses the keyboard and player 2 the first controller.

**Match setup.** The main menu has a **first to N** chooser (1 to 99 round
wins, buttons for -10 / -1 / +1 / +10), a **pace** chooser and the mode
buttons. Pace stretches every action's timing: 100% is the original (fast)
speed, higher is slower and easier to read (70% to 250%, default 140%). Menus work with
the mouse, the arrow keys + Enter, or the d-pad + A. Each round starts with full
health and stamina. A double KO scores for nobody. When a match ends, both
players must confirm to start a rematch.

Lock-on is automatic: both knights face each other within 5 tiles.
The HUD help text switches to controller buttons once you use a pad.

## Rules

* **Guard and attacks.** Your attack comes from the side you are guarding.
  Each knight shows its guard as a steel arc on that side of its body. When
  the rival winds up, a red arc (orange and thicker for a heavy) fills up
  around *you* on the side the swing will land. Move your guard arc under it
  to block. The rival's guard icon above its head is also mirrored to show
  that side.
* Times below are at the default 140% pace.
* **Light**: 12 dmg, 0.7 s wind-up. **Heavy**: 24 dmg, 1.25 s wind-up.
* **Chains**: if you attack again within 0.7 s of recovering, the attack winds
  up 15% faster. The third attack in a chain is a finisher (x1.35 damage).
* **Parry**: throw a heavy toward the incoming attack in its last 0.4 s (the
  incoming arc, the timer ring and the attacker's blade turn gold). This staggers the attacker and drains their stamina.
  After parrying a light, your light is guaranteed. After parrying a heavy, your
  guard break is guaranteed.
* **Feint**: cancel a heavy before the parry window with Q, Space or E. Space
  turns it into a guard break and E turns it into a bash.
* **Guard break**: unblockable grab with a 0.4 s wind-up. If the target was
  guarding, they can counter with Space within 0.5 s. A guard break landed
  while the target is recovering cannot be countered. Attacks in wind-up
  bounce it. After it lands, throw the target 2 tiles (into a wall: **wall
  splat**, long stun) or hit them freely.
* **Shoulder bash** (E, or dodge toward the rival then Heavy): unblockable, 0.55 s wind-up, lunges 1 tile if the target
  is 2 tiles away. It knocks the target back and staggers them (guaranteed
  light; wall splat gives a guaranteed heavy). Dodge it, or it whiffs and
  leaves you open for 1.25 s.
* **Stamina**: every action costs stamina. If you don't have enough, the action
  doesn't happen. Stamina regenerates after 1 s without spending any.
* **Reading the arena.** A dashed grey ring under a knight means it is
  recovering and open to punishes. A pulsing ring with circling stars means it
  is stunned (staggered or guard broken). Hits, blocks and parries freeze the
  action for a few frames (hitstop), shake the screen and throw sparks, and
  the pale part of a health bar shows the damage just taken.
* Stuns cannot be chained forever. A target that is already staggered or guard
  broken cannot be bashed or grabbed again. The only exception is a parry
  stagger, which allows a guard break.

## Online play

Online matches use **rollback netcode**: only inputs are sent, both machines
run the same deterministic simulation, your own inputs are applied after a
fixed 2-frame delay, and the opponent's missing inputs are predicted. When a
prediction turns out wrong the game rewinds to that frame and replays up to
the present (at most 8 frames). The HUD shows the connection type, ping and
the size of the last rollback. Both peers exchange state checksums twice a
second, so a desync is reported instead of going unnoticed.

### Lobby (6-character codes)

1. Someone runs the matchmaking server (below).
2. **Online Lobby** -> enter your name and the server address (`host:port`) ->
   **Connect**.
3. **Create a lobby** to get a code like `K7QX2M`, or type a friend's code and
   **Join**. A lobby holds up to **10 people** and up to **5 duels at the same
   time**.
4. Select an idle player and **Challenge** them (with your first-to and pace
   settings).
   They accept or decline.

When a duel starts, the two games try to connect directly over UDP (hole
punching through home routers). If that fails within 6 seconds, the match
falls back to being relayed through the server, which always works but adds
some latency. Leaving a duel puts both players back in the lobby.

### Direct IP

**Direct IP** -> **Host** opens a UDP port (default 24690). The other player
enters `your.ip.address:24690` and presses **Join**. Over the internet the host
must forward that UDP port on their router. On a LAN it works as is. The host's
first-to and pace settings are used.

### Running the matchmaking server

The server is one Python file with no dependencies (Python 3.9+):

```
python3 server/matchmaker.py --port 24680 --udp-port 24681
```

Open TCP 24680 (lobby messages and the relay) and UDP 24681 (used to find each
player's public address for hole punching) on the server's firewall. Players
connect with `server-address:24680`. The server only introduces players and
relays when needed. It never runs the game simulation.

## Testing

* `python3 -m unittest discover -s server`: matchmaking server (codes, the 10
  member and 5 duel limits, challenges, UDP registration, relay, disconnects).
* `godot --headless --path . -- --run-tests`: determinism, save/load, and rollback
  sessions over a simulated link with latency, jitter and 20% packet loss. Both
  peers are compared against a plain replay of the confirmed inputs.
* `ci/net_test.sh`: starts the server and has pairs of headless games play
  real online matches against each other: lobby with hole punching, lobby with
  the relay, and direct IP.

All of these run in CI on every push.

## Files

* `scripts/sim/`: the deterministic simulation. `fighter.gd` (state machine and
  all combat rules, in integer frames), `duel_sim.gd` (rounds, inputs, map,
  save/load, checksum), `input_bits.gd` (16-bit input format), `ai.gd`
* `scripts/net/`: `rollback_session.gd` (rollback netcode), `lobby_client.gd`,
  `hole_puncher.gd`, `direct_link.gd`, `online_duel.gd` (picks punch, relay or
  direct), and the UDP / relay / in-memory transports
* `scripts/game.gd`: modes, the 60 Hz loop, lobby handling, map drawing
* `scripts/local_input.gd`: keyboard and controller reading
* `scripts/view/`, `scripts/ui/`: knight drawing, HUD, menus
* `server/matchmaker.py`: lobby and relay server, with `test_matchmaker.py`
* `scripts/tests/`: engine tests and the online test bot

Tuning constants are at the top of `scripts/sim/fighter.gd` (times are in
frames at 60 per second). Durations marked `(T)` are base values at 100% pace;
the match's pace scales them at runtime through `DuelSim.t()`. The default and
the allowed range of the pace are `DEFAULT_TEMPO`, `MIN_TEMPO` and `MAX_TEMPO`
in `scripts/sim/duel_sim.gd` (keep `server/matchmaker.py` in step). Hitstop
lengths are the `HITSTOP_*` constants. The
impact effects are in `scripts/view/fx.gd`.

See [`docs/MULTIPLAYER_PLAN.md`](docs/MULTIPLAYER_PLAN.md) for the design of
the online mode.
