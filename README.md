# otakos-knight-duel-2026

A top-down, tile-based duel built on a **three-direction guard system**
(left / top / right). Movement steps tile by tile like an RPG Maker map. Combat
runs in real time because blocks and parries depend on timing. You play one
original two-handed longsword knight against an AI copy of the same knight.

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
| Dodge (i-frames) | Shift + direction (Shift alone = back-step) | A / Cross + left stick (A alone = back-step) |
| Feint (heavy only) | Q | B / Circle |
| Shoulder bash | E, or forward dodge + Heavy | Dodge toward the rival + RT / R2 |
| Throw (while holding a guard break) | a direction | Left stick |
| Training mode (AI only defends) | T | View / Back (Share) |
| Back to match setup / Quit | R / Esc | Start (Options) / - |

**Match setup.** Every match starts on a setup screen where you choose
**first to N** round wins, from 1 to 99:

| Setup / results | Keyboard | Controller |
|---|---|---|
| Change by 1 | A / D or Left / Right | D-pad or left stick left / right |
| Change by 10 | W / S or Up / Down | D-pad or left stick up / down |
| Start match | Enter or Space | A / Cross or Start |
| Rematch (results screen) | Enter or Space | A / Cross |
| Back to setup (results screen) | R or Backspace | B / Circle |

Hold a direction to change the number quickly. Each round starts with full
health and stamina. A double KO scores for nobody.

Lock-on is automatic: both knights face each other within 5 tiles.
The HUD help text switches to controller buttons once you use a pad.

## Rules

* **Guard and attacks.** Your attack comes from the side you are guarding.
  The rival's guard icon is mirrored to show the side its attacks will land on
  *you*. When that side turns red (orange and pulsing for a heavy), set your
  guard to the same side to block.
* **Light**: 12 dmg, 0.5 s wind-up. **Heavy**: 24 dmg, 0.9 s wind-up.
* **Chains**: if you attack again within 0.5 s of recovering, the attack winds
  up 15% faster. The third attack in a chain is a finisher (x1.35 damage).
* **Parry**: throw a heavy toward the incoming attack in its last 0.3 s (the
  timer ring turns gold). This staggers the attacker and drains their stamina.
  After parrying a light, your light is guaranteed. After parrying a heavy, your
  guard break is guaranteed.
* **Feint**: cancel a heavy before the parry window with Q, Space or E. Space
  turns it into a guard break and E turns it into a bash.
* **Guard break**: unblockable grab with a 0.3 s wind-up. If the target was
  guarding, they can counter with Space within 0.35 s. A guard break landed
  while the target is recovering cannot be countered. Attacks in wind-up
  bounce it. After it lands, throw the target 2 tiles (into a wall: **wall
  splat**, long stun) or hit them freely.
* **Shoulder bash** (E, or dodge toward the rival then Heavy): unblockable, 0.4 s wind-up, lunges 1 tile if the target
  is 2 tiles away. It knocks the target back and staggers them (guaranteed
  light; wall splat gives a guaranteed heavy). Dodge it, or it whiffs and
  leaves you open for 0.9 s.
* **Stamina**: every action costs stamina. If you don't have enough, the action
  doesn't happen. Stamina regenerates after 0.7 s without spending any.
* Stuns cannot be chained forever. A target that is already staggered or guard
  broken cannot be bashed or grabbed again. The only exception is a parry
  stagger, which allows a guard break.

## Files

* `scripts/fighter.gd`: fighter state machine, all timing and combat rules, drawing
* `scripts/game.gd`: grid, walls, pathing, input map (created in code), match flow
* `scripts/ai.gd`: reactive AI (reaction delay, guessing, parries, feints, counters)
* `scripts/hud.gd`, `scripts/float_text.gd`: UI

Tuning constants are at the top of `fighter.gd`.

See [`docs/MULTIPLAYER_PLAN.md`](docs/MULTIPLAYER_PLAN.md) for the plan to add online peer-to-peer play.
