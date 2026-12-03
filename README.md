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

| Action | Keys |
|---|---|
| Move (8-way, grid) | W A S D |
| Dodge (i-frames) | Shift + direction (Shift alone = back-step) |
| Guard left / top / right | J / I / L  (or arrow keys) |
| Light attack | U or Left Mouse |
| Heavy attack | O or Right Mouse |
| Feint (heavy only) | Q |
| Guard break / counter a guard break | Space |
| Shoulder bash | E |
| Throw (while holding a guard break) | a direction |
| Training mode (AI only defends) | T |
| Restart / Quit | R / Esc |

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
* **Shoulder bash**: unblockable, 0.4 s wind-up, lunges 1 tile if the target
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
