class_name Hud
extends Node2D
## Bottom panel (health, stamina, score, controls, network stats) and the
## in-arena banners (round intro, round result, match result, net problems).

const PANEL_Y := 512.0
const W := 768.0

var game: Game
## Health shown by the pale "damage taken" bar, which drains down to the real
## health shortly after a hit so you can see how much it took.
var _ghost_hp: Array[float] = [Fighter.MAX_HP, Fighter.MAX_HP]
var _ghost_delay: Array[float] = [0.0, 0.0]


func _process(delta: float) -> void:
	if game == null or game.sim == null:
		return
	for i in 2:
		var hp := float(game.sim.fighters[i].hp)
		if hp >= _ghost_hp[i]:
			_ghost_hp[i] = hp
			_ghost_delay[i] = 0.45
		elif _ghost_delay[i] > 0.0:
			_ghost_delay[i] -= delta
		else:
			_ghost_hp[i] = move_toward(_ghost_hp[i], hp, 60.0 * delta)


func _draw() -> void:
	if game == null or game.sim == null or not game.in_match():
		return
	var font := ThemeDB.fallback_font
	var sim := game.sim
	draw_rect(Rect2(0, PANEL_Y, W, 640 - PANEL_Y), Color(0.08, 0.08, 0.1))
	draw_line(Vector2(0, PANEL_Y), Vector2(W, PANEL_Y), Color(0.5, 0.45, 0.3), 2.0)

	# The local player's block is always on the left.
	var left := game.viewer
	_fighter_block(left, 16.0, font)
	_fighter_block(1 - left, W - 16.0 - 240.0, font)

	var score := "%d  -  %d" % [sim.score[left], sim.score[1 - left]]
	draw_string(font, Vector2(0, PANEL_Y + 26), score, HORIZONTAL_ALIGNMENT_CENTER, W, 20, Color(1, 0.9, 0.6))
	draw_string(font, Vector2(0, PANEL_Y + 42), "First to %d  -  Pace %d%%  -  %s" % [
		sim.first_to, sim.tempo, game.mode_label()],
		HORIZONTAL_ALIGNMENT_CENTER, W, 11, Color(0.85, 0.8, 0.65))
	var info := game.net_info()
	if info == "":
		info = ("Back: training   " if game.mode == Game.Mode.AI else "") + "Esc / Start: menu"
		if not game.using_pad and game.mode == Game.Mode.AI:
			info = "T: training   Esc: menu"
	draw_string(font, Vector2(0, PANEL_Y + 56), info, HORIZONTAL_ALIGNMENT_CENTER, W, 10, Color(0.55, 0.6, 0.65))

	var lines := [
		"Move WASD   Dodge: hold Shift, then dir   Guard J / I / L (or arrows)   Light U / LMB   Heavy O / RMB",
		"Guard Break Space (press when grabbed to counter)   Bash E or forward dodge + Heavy   Feint Q",
		"Block: put your guard arc under the red arc on you.  Parry: Heavy while it is gold.",
	]
	if game.mode == Game.Mode.LOCAL:
		lines[2] = "P2 uses the first controller. Block: match your guard (panel) to the red side above your rival."
	elif game.using_pad:
		lines = [
			"Move L-stick   Guard R-stick   Light RB   Heavy RT   Guard Break X   Dodge hold A, then L-stick   Feint B",
			"Shoulder Bash: dodge toward the rival + RT   Counter GB: X when grabbed   Throw: L-stick after a GB",
			"Block: match your guard to the red side above the rival.  Parry: Heavy into it while its ring is gold.",
		]
	for i in lines.size():
		draw_string(font, Vector2(0, PANEL_Y + 90 + i * 15), lines[i], HORIZONTAL_ALIGNMENT_CENTER, W, 12, Color(0.8, 0.8, 0.85))

	_draw_banner(font)


func _draw_banner(font: Font) -> void:
	var sim := game.sim
	var problem := game.net_problem()
	if problem != "":
		draw_rect(Rect2(0, 0, W, PANEL_Y), Color(0, 0, 0, 0.5))
		_banner(font, problem, Color(1, 0.6, 0.3), "Esc / B: back")
		return
	match sim.phase:
		DuelSim.Phase.ROUND_INTRO:
			_banner(font, "ROUND %d" % sim.round_num, Color(1, 0.9, 0.6),
				"FIGHT!" if sim.phase_time < 36 else "First to %d" % sim.first_to)
		DuelSim.Phase.ROUND_OVER:
			var w := sim.round_winner()
			if w < 0:
				_banner(font, "DOUBLE KO", Color.WHITE, "")
			else:
				_banner(font, "ROUND TO " + game.side_name(w).to_upper(), game.side_color(w), "")
		DuelSim.Phase.MATCH_OVER:
			draw_rect(Rect2(0, 0, W, PANEL_Y), Color(0, 0, 0, 0.5))
			var w := sim.match_winner()
			var title: String
			var col: Color
			if game.mode == Game.Mode.LOCAL:
				title = "%s WINS" % game.side_name(w).to_upper()
				col = game.side_color(w)
			elif w == game.viewer:
				title = "VICTORY"
				col = Color(1, 0.85, 0.3)
			else:
				title = "DEFEAT"
				col = Color(1, 0.3, 0.25)
			_banner(font, title, col, "%d - %d" % [sim.score[game.viewer], sim.score[1 - game.viewer]])
			var again := "Rematch: A / Enter / Space     Leave: Esc / B"
			if game.mode == Game.Mode.ONLINE or game.mode == Game.Mode.LOCAL:
				var mine := "ready" if sim.ready[game.viewer] else "press to rematch"
				var theirs := "ready" if sim.ready[1 - game.viewer] else "waiting"
				again += "\nYou: %s    %s: %s" % [mine, game.side_name(1 - game.viewer), theirs]
			var y := 330.0
			for line in again.split("\n"):
				draw_string(font, Vector2(0, y), line, HORIZONTAL_ALIGNMENT_CENTER, W, 16, Color(0.85, 0.85, 0.9))
				y += 22.0


func _banner(font: Font, title: String, col: Color, sub: String) -> void:
	draw_string_outline(font, Vector2(0, 240), title, HORIZONTAL_ALIGNMENT_CENTER, W, 52, 8, Color.BLACK)
	draw_string(font, Vector2(0, 240), title, HORIZONTAL_ALIGNMENT_CENTER, W, 52, col)
	if sub != "":
		draw_string_outline(font, Vector2(0, 285), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 24, 6, Color.BLACK)
		draw_string(font, Vector2(0, 285), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 24, Color.WHITE)


func _fighter_block(idx: int, x: float, font: Font) -> void:
	var f := game.sim.fighters[idx]
	var y := PANEL_Y + 12.0
	draw_string(font, Vector2(x, y + 10), game.side_name(idx).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
		game.side_color(idx).lightened(0.4))
	# Health
	var hp_r := Rect2(x, y + 18, 240, 14)
	draw_rect(hp_r, Color(0.2, 0.05, 0.05))
	draw_rect(Rect2(hp_r.position, Vector2(240.0 * _ghost_hp[idx] / Fighter.MAX_HP, 14)), Color(1, 0.85, 0.7))
	draw_rect(Rect2(hp_r.position, Vector2(240.0 * f.hp / Fighter.MAX_HP, 14)), Color(0.8, 0.2, 0.2))
	draw_rect(hp_r, Color(0, 0, 0), false, 1.0)
	draw_string(font, Vector2(x + 4, y + 30), "%d / %d" % [f.hp, Fighter.MAX_HP], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	# Stamina
	var st_r := Rect2(x, y + 36, 240, 8)
	var low := f.stamina < Fighter.HEAVY_COST
	draw_rect(st_r, Color(0.05, 0.1, 0.2))
	draw_rect(Rect2(st_r.position, Vector2(240.0 * f.stamina / Fighter.MAX_STAMINA, 8)),
		Color(0.9, 0.5, 0.2) if low else Color(0.3, 0.6, 1.0))
	draw_rect(st_r, Color(0, 0, 0), false, 1.0)
	# Guard in the knight's own frame (what its player has selected).
	draw_string(font, Vector2(x, y + 54), "Guard: " + Fighter.dir_name(f.guard), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.7, 0.7, 0.75))
