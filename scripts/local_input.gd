class_name LocalInput
extends RefCounted
## Samples one local player's controls into InputBits.
##
## Devices are read directly (not through the merged InputMap), so local
## versus can give player 1 the keyboard and player 2 a controller.
## Guard is "sticky": the last chosen side is sent every frame, which is how
## the right stick behaves and also lets a guard pressed during an attack apply
## as soon as the attack ends.

enum Device { KEYBOARD, PAD, ANY }

const STICK_DEADZONE := 0.5
const GUARD_STICK_THRESHOLD := 0.6
const TRIGGER_THRESHOLD := 0.5

var device: Device = Device.ANY
var pad_id := 0
var desired_guard := -1
var _prev_guard_keys := 0


func _init(dev: Device = Device.ANY, pad: int = 0) -> void:
	device = dev
	pad_id = pad


func reset() -> void:
	desired_guard = -1
	_prev_guard_keys = 0


func sample() -> int:
	var move_dir := Vector2i.ZERO
	var buttons := 0
	if device != Device.PAD:
		var kb := _keyboard()
		move_dir = kb[0]
		buttons |= kb[1]
	if device != Device.KEYBOARD:
		var pad := _pad()
		if move_dir == Vector2i.ZERO:
			move_dir = pad[0]
		buttons |= pad[1]
	return InputBits.make(move_dir, desired_guard, buttons)


func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)


func _keyboard() -> Array:
	var move_dir := Vector2i(int(_key(KEY_D)) - int(_key(KEY_A)), int(_key(KEY_S)) - int(_key(KEY_W)))
	# Guard keys: the most recently pressed one wins.
	var mask := 0
	if _key(KEY_J) or _key(KEY_LEFT):
		mask |= 1
	if _key(KEY_I) or _key(KEY_UP):
		mask |= 2
	if _key(KEY_L) or _key(KEY_RIGHT):
		mask |= 4
	var fresh := mask & ~_prev_guard_keys
	_prev_guard_keys = mask
	if fresh & 1:
		desired_guard = Fighter.G_LEFT
	elif fresh & 2:
		desired_guard = Fighter.G_TOP
	elif fresh & 4:
		desired_guard = Fighter.G_RIGHT

	var b := 0
	if _key(KEY_U) or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		b |= InputBits.LIGHT
	if _key(KEY_O) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		b |= InputBits.HEAVY
	if _key(KEY_SPACE):
		b |= InputBits.GUARD_BREAK | InputBits.CONFIRM
	if _key(KEY_E):
		b |= InputBits.BASH
	if _key(KEY_Q):
		b |= InputBits.FEINT
	if _key(KEY_SHIFT):
		b |= InputBits.DODGE
	if _key(KEY_ENTER) or _key(KEY_KP_ENTER):
		b |= InputBits.CONFIRM
	return [move_dir, b]


func _pad() -> Array:
	var id := pad_id
	if not Input.get_connected_joypads().has(id):
		return [Vector2i.ZERO, 0]
	var lx := Input.get_joy_axis(id, JOY_AXIS_LEFT_X)
	var ly := Input.get_joy_axis(id, JOY_AXIS_LEFT_Y)
	var move_dir := Vector2i(
		(1 if lx > STICK_DEADZONE else (-1 if lx < -STICK_DEADZONE else 0)),
		(1 if ly > STICK_DEADZONE else (-1 if ly < -STICK_DEADZONE else 0)))
	if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_LEFT):
		move_dir.x = -1
	elif Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_RIGHT):
		move_dir.x = 1
	if Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_UP):
		move_dir.y = -1
	elif Input.is_joy_button_pressed(id, JOY_BUTTON_DPAD_DOWN):
		move_dir.y = 1

	# Right stick picks the closest guard (down = no change).
	var v := Vector2(Input.get_joy_axis(id, JOY_AXIS_RIGHT_X), Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y))
	if v.length() >= GUARD_STICK_THRESHOLD:
		var a := rad_to_deg(v.angle())   # 0 = right, -90 = up, +-180 = left
		if a >= -135.0 and a <= -45.0:
			desired_guard = Fighter.G_TOP
		elif a > -45.0 and a < 60.0:
			desired_guard = Fighter.G_RIGHT
		elif a < -135.0 or a > 120.0:
			desired_guard = Fighter.G_LEFT

	var b := 0
	if Input.is_joy_button_pressed(id, JOY_BUTTON_RIGHT_SHOULDER):
		b |= InputBits.LIGHT
	if Input.get_joy_axis(id, JOY_AXIS_TRIGGER_RIGHT) > TRIGGER_THRESHOLD:
		b |= InputBits.HEAVY
	if Input.is_joy_button_pressed(id, JOY_BUTTON_X):
		b |= InputBits.GUARD_BREAK
	if Input.is_joy_button_pressed(id, JOY_BUTTON_B):
		b |= InputBits.FEINT
	if Input.is_joy_button_pressed(id, JOY_BUTTON_A):
		b |= InputBits.DODGE | InputBits.CONFIRM
	if Input.is_joy_button_pressed(id, JOY_BUTTON_START):
		b |= InputBits.CONFIRM
	return [move_dir, b]
