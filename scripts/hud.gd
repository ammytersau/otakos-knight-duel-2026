class_name Hud
extends Node2D
## Bottom panel: health, stamina, mode and controls. Also the result overlay.

const PANEL_Y := 512.0
const W := 768.0

var game: Game


func _draw() -> void:
	if game == null or game.player == null:
		return
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(0, PANEL_Y, W, 640 - PANEL_Y), Color(0.08, 0.08, 0.1))
	draw_line(Vector2(0, PANEL_Y), Vector2(W, PANEL_Y), Color(0.5, 0.45, 0.3), 2.0)

	_fighter_block(game.player, 16.0, font)
	_fighter_block(game.enemy, W - 16.0 - 240.0, font)

	var mode := "TRAINING - rival only defends" if game.training else "DUEL"
	draw_string(font, Vector2(0, PANEL_Y + 24), mode, HORIZONTAL_ALIGNMENT_CENTER, W, 15, Color(1, 0.9, 0.6))
	draw_string(font, Vector2(0, PANEL_Y + 42), "View/Back: toggle training   Start: restart" if game.using_pad else "T: toggle training   R: restart", HORIZONTAL_ALIGNMENT_CENTER, W, 11, Color(0.6, 0.6, 0.65))

	var lines := [
		"Move WASD   Dodge Shift+dir   Guard J / I / L (or arrows)   Light U / LMB   Heavy O / RMB",
		"Guard Break Space (press when grabbed to counter)   Bash E or forward dodge + Heavy   Feint Q",
		"Block: match your guard to the red side above the rival.  Parry: Heavy into it while its ring is gold.",
	]
	if game.using_pad:
		lines = [
			"Move L-stick   Guard R-stick   Light RB   Heavy RT   Guard Break X   Dodge A + L-stick   Feint B",
			"Shoulder Bash: dodge toward the rival + RT   Counter GB: X when grabbed   Throw: L-stick after a GB",
			"Block: match your guard to the red side above the rival.  Parry: Heavy into it while its ring is gold.",
		]
	for i in lines.size():
		draw_string(font, Vector2(0, PANEL_Y + 90 + i * 15), lines[i], HORIZONTAL_ALIGNMENT_CENTER, W, 12, Color(0.8, 0.8, 0.85))

	if game.game_over:
		draw_rect(Rect2(0, 0, W, PANEL_Y), Color(0, 0, 0, 0.45))
		var col := Color(1, 0.85, 0.3) if game.result_text == "VICTORY" else Color(1, 0.3, 0.25)
		draw_string_outline(font, Vector2(0, 240), game.result_text, HORIZONTAL_ALIGNMENT_CENTER, W, 56, 8, Color.BLACK)
		draw_string(font, Vector2(0, 240), game.result_text, HORIZONTAL_ALIGNMENT_CENTER, W, 56, col)
		draw_string(font, Vector2(0, 285), "Press R to fight again", HORIZONTAL_ALIGNMENT_CENTER, W, 18, Color.WHITE)


func _fighter_block(f: Fighter, x: float, font: Font) -> void:
	var y := PANEL_Y + 12.0
	draw_string(font, Vector2(x, y + 10), f.display_name.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, f.tabard_color.lightened(0.4))
	# Health
	var hp_r := Rect2(x, y + 18, 240, 14)
	draw_rect(hp_r, Color(0.2, 0.05, 0.05))
	draw_rect(Rect2(hp_r.position, Vector2(240.0 * f.hp / Fighter.MAX_HP, 14)), Color(0.8, 0.2, 0.2))
	draw_rect(hp_r, Color(0, 0, 0), false, 1.0)
	draw_string(font, Vector2(x + 4, y + 30), "%d / %d" % [int(ceilf(f.hp)), int(Fighter.MAX_HP)], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	# Stamina
	var st_r := Rect2(x, y + 36, 240, 8)
	var low := f.stamina < Fighter.HEAVY_COST
	draw_rect(st_r, Color(0.05, 0.1, 0.2))
	draw_rect(Rect2(st_r.position, Vector2(240.0 * f.stamina / Fighter.MAX_STAMINA, 8)),
		Color(0.9, 0.5, 0.2) if low else Color(0.3, 0.6, 1.0))
	draw_rect(st_r, Color(0, 0, 0), false, 1.0)
	draw_string(font, Vector2(x, y + 54), "Guard: " + Fighter.dir_name(f.shown_side(f.guard)), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.7, 0.7, 0.75))
