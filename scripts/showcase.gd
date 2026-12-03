class_name Showcase
extends Node
## Scripted screenshot tour. Run with:
##   godot --path . -- --showcase=/absolute/output/dir
## Each shot sets up a moment directly, steps the simulation, and saves a PNG.
## No shot shows the shoulder-bash speech bubble.

const SHOTS := 10

var game: Game
var out_dir := ""
var _saved := 0


func run() -> void:
	game.manual = true
	game.shake_enabled = false
	FighterView.pulse_override = 1.0
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _frames(5)

	# 1. Match setup (main menu with the first-to chooser).
	game.menus.first_to = 5
	game.menus.show_screen(Menus.Screen.MAIN)
	await _shot("01_match_setup")

	var p: Fighter
	var e: Fighter

	# 2. Rival winds up a heavy from the side it shows on the left; you guard it.
	_reset(Vector2i(4, 4), Vector2i(5, 4))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	e.set_guard(Fighter.mirror(Fighter.G_LEFT))
	p.set_guard(Fighter.G_LEFT)
	e.try_heavy()
	_step(21)
	await _shot("02_incoming_heavy")

	# 3. Parry window: the timer ring turns gold near the end of the wind-up.
	_reset(Vector2i(4, 4), Vector2i(5, 3))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	e.set_guard(Fighter.mirror(Fighter.G_TOP))
	p.set_guard(Fighter.G_RIGHT)
	e.try_light()
	_step(game.sim.t(Fighter.LIGHT_WINDUP) - 12)
	await _shot("03_parry_window")

	# 4. Parry: heavy into the incoming attack during the window.
	_reset(Vector2i(6, 3), Vector2i(7, 3))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	e.set_guard(Fighter.mirror(Fighter.G_RIGHT))
	e.try_heavy()
	_step(game.sim.t(Fighter.HEAVY_WINDUP) - 12)
	p.set_guard(Fighter.G_RIGHT)
	p.try_heavy()
	_step(7)
	await _shot("04_parry")

	# 5. Shoulder bash knock-back (speech bubble hidden for this shot).
	_reset(Vector2i(3, 3), Vector2i(5, 3))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	p.try_bash()
	_step(game.sim.t(Fighter.BASH_WINDUP_TIME) + 3)
	p.clear_shout()
	e.clear_shout()
	await _shot("05_bashed")

	# 6. Guard break, then a throw into the wall.
	_reset(Vector2i(8, 4), Vector2i(9, 4))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	p.try_guard_break()
	_step(game.sim.t(Fighter.GB_WINDUP_TIME) + Fighter.HITSTOP_GRAB + game.sim.t(Fighter.TECH_WINDOW) + 3)
	await _shot("06_guard_break")
	p.try_throw(Vector2i.RIGHT)
	_step(6)
	await _shot("07_wall_splat")

	# 8. Controller HUD while the rival winds up a light.
	_reset(Vector2i(5, 5), Vector2i(6, 4))
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	game.using_pad = true
	e.set_guard(Fighter.mirror(Fighter.G_RIGHT))
	p.set_guard(Fighter.G_TOP)
	e.try_light()
	_step(9)
	await _shot("08_controller_hud")
	game.using_pad = false

	# 9. Online lobby screen (sample data; no server needed).
	game.mode = Game.Mode.NONE
	game.menus.first_to = 3
	game.menus.set_lobby({
		"code": "K7QX2M", "duels": 1, "max_members": 10, "max_duels": 5,
		"members": [
			{"id": 1, "name": "Ser Otakos", "status": "idle"},
			{"id": 2, "name": "Brannoc", "status": "dueling"},
			{"id": 3, "name": "Ilse", "status": "dueling"},
			{"id": 4, "name": "Marrow", "status": "idle"},
			{"id": 5, "name": "Vey", "status": "idle"},
		]}, 1)
	game.menus.set_incoming({"from": 4, "name": "Marrow", "first_to": 5})
	game.menus.show_screen(Menus.Screen.LOBBY)
	await _shot("09_online_lobby")
	game.menus.set_incoming({})

	# 10. Winning the deciding round of a first-to-1 match.
	_reset(Vector2i(4, 3), Vector2i(5, 3), 1)
	p = game.sim.fighters[0]
	e = game.sim.fighters[1]
	e.hp = 5
	e.set_guard(Fighter.G_LEFT)
	p.set_guard(Fighter.G_TOP)
	p.try_heavy()
	_step(game.sim.t(Fighter.HEAVY_WINDUP) + 3)
	_step(DuelSim.ROUND_OVER_FRAMES + 3)
	await _shot("10_victory")

	print("showcase: %d/%d shots saved" % [_saved, SHOTS])
	get_tree().quit(0 if _saved == SHOTS else 1)


## Start a fresh match vs the (idle) AI, skip the intro and place the knights.
func _reset(pc: Vector2i, ec: Vector2i, first_to: int = 5) -> void:
	game.start_offline(Game.Mode.AI, false, first_to)
	var sim := game.sim
	sim.phase = DuelSim.Phase.FIGHT
	sim.phase_time = 0
	sim.fighters[0].reset_for_round(pc)
	sim.fighters[1].reset_for_round(ec)
	sim.fighters[0].facing = Vector2i(signi(ec.x - pc.x), 0) if ec.x != pc.x else Vector2i(0, signi(ec.y - pc.y))
	sim.fighters[1].facing = -sim.fighters[0].facing
	for v in game.views:
		v.snap()
	_step(1)


func _step(frames: int) -> void:
	for i in frames:
		game.sim.step(0, 0)
		game.drain_events()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(shot_name: String) -> void:
	for v in game.views:
		v.snap()
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := out_dir.path_join(shot_name + ".png")
	var err := img.save_png(path)
	if err == OK:
		_saved += 1
	print("showcase: saved %s (%s)" % [path, error_string(err)])
