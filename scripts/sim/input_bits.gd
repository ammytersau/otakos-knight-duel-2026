class_name InputBits
extends RefCounted
## One player's input for one frame, packed into 16 bits so it can be sent
## over the network and replayed exactly.
##
## bits 0-1  move x   (0 none, 1 = -1, 2 = +1)
## bits 2-3  move y
## bits 4-5  guard    (0 no request, 1 left, 2 top, 3 right)
## bits 6-12 buttons  (held state; the simulation detects presses itself)

const MOVE_Y_SHIFT := 2
const GUARD_SHIFT := 4
const LIGHT := 1 << 6
const HEAVY := 1 << 7
const GUARD_BREAK := 1 << 8
const BASH := 1 << 9
const FEINT := 1 << 10
const DODGE := 1 << 11
const CONFIRM := 1 << 12
const BUTTONS := LIGHT | HEAVY | GUARD_BREAK | BASH | FEINT | DODGE | CONFIRM
const MASK := 0x1FFF


static func make(move_dir: Vector2i, guard_dir: int, buttons: int) -> int:
	return _enc(move_dir.x) | (_enc(move_dir.y) << MOVE_Y_SHIFT) \
		| ((clampi(guard_dir, -1, 2) + 1) << GUARD_SHIFT) | (buttons & BUTTONS)


static func move(bits: int) -> Vector2i:
	return Vector2i(_dec(bits & 3), _dec((bits >> MOVE_Y_SHIFT) & 3))


## -1 = no request, otherwise Fighter.G_LEFT / G_TOP / G_RIGHT.
static func guard(bits: int) -> int:
	return ((bits >> GUARD_SHIFT) & 3) - 1


static func _enc(v: int) -> int:
	if v < 0:
		return 1
	if v > 0:
		return 2
	return 0


static func _dec(b: int) -> int:
	if b == 1:
		return -1
	if b == 2:
		return 1
	return 0
