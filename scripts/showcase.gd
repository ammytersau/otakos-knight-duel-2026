class_name Showcase
extends Node
## Scripted screenshot tour. Run with:
##   godot --path . -- --showcase=/absolute/output/dir
## Each shot sets up a moment directly, steps the simulation, and saves a PNG.

var game: Game
var out_dir := ""

const DT := 1.0 / 60.0


func run() -> void:
	game.manual = true
	game.ai_enabled = false
	Fighter.pulse_override = 1.0
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _frames(5)

	var p := game.player
	var e := game.enemy

	# 1. Match setup screen.
	game.first_to = 5
	game.to_menu()
	game.step(0.0)
	await _shot("01_match_setup")

	# 2. Rival winds up a heavy from the side it shows on the left; you guard it.
	_reset(Vector2i(4, 4), Vector2i(5, 4))
	e.set_guard(Fighter.mirror(Fighter.G_LEFT))
	p.set_guard(Fighter.G_LEFT)
	e.try_heavy()
	_step(0.35)
	await _shot("02_incoming_heavy")

	# 3. Parry window: the timer ring turns gold in the last 0.3 s.
	_reset(Vector2i(4, 4), Vector2i(5, 3))
	e.set_guard(Fighter.mirror(Fighter.G_TOP))
	p.set_guard(Fighter.G_RIGHT)
	e.try_light()
	_step(Fighter.LIGHT_WINDUP - 0.2)
	await _shot("03_parry_window")

	# 4. Parry: heavy into the incoming attack during the window.
	_reset(Vector2i(6, 3), Vector2i(7, 3))
	e.set_guard(Fighter.mirror(Fighter.G_RIGHT))
	e.try_heavy()
	_step(Fighter.HEAVY_WINDUP - 0.2)
	p.set_guard(Fighter.G_RIGHT)
	p.try_heavy()
	_step(0.12)
	await _shot("04_parry")

	# 5. Shoulder bash knock-back (speech bubble hidden for this shot).
	_reset(Vector2i(3, 3), Vector2i(5, 3))
	p.try_bash()
	_step(Fighter.BASH_WINDUP_TIME + 0.05)
	p.clear_shout()
	e.clear_shout()
	await _shot("05_bashed")

	# 6. Guard break, then a throw into the wall.
	_reset(Vector2i(8, 4), Vector2i(9, 4))
	p.try_guard_break()
	_step(Fighter.GB_WINDUP_TIME + Fighter.TECH_WINDOW + 0.05)
	await _shot("06_guard_break")
	p.try_throw(Vector2i.RIGHT)
	_step(0.1)
	await _shot("07_wall_splat")

	# 8. Controller HUD while the rival winds up a light.
	_reset(Vector2i(5, 5), Vector2i(6, 4))
	game.using_pad = true
	e.set_guard(Fighter.mirror(Fighter.G_RIGHT))
	p.set_guard(Fighter.G_TOP)
	e.try_light()
	_step(0.15)
	await _shot("08_controller_hud")
	game.using_pad = false

	# 9. Winning the deciding round of a first-to-1 match.
	game.first_to = 1
	_reset(Vector2i(4, 3), Vector2i(5, 3))
	e.hp = 5.0
	e.set_guard(Fighter.G_LEFT)
	p.set_guard(Fighter.G_TOP)
	p.try_heavy()
	_step(Fighter.HEAVY_WINDUP + 0.05)
	_step(Game.ROUND_OVER_TIME + 0.05)
	await _shot("09_victory")

	get_tree().quit()


## Start a fresh match, skip the round intro and place the knights.
func _reset(pc: Vector2i, ec: Vector2i) -> void:
	game.start_match()
	game.reset_fighters(pc, ec)
	game.phase = Game.Phase.FIGHT
	game.step(0.0)


func _step(seconds: float) -> void:
	var n := int(round(seconds / DT))
	for i in n:
		game.step(DT)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(shot_name: String) -> void:
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := out_dir.path_join(shot_name + ".png")
	var err := img.save_png(path)
	print("showcase: saved %s (%s)" % [path, error_string(err)])
