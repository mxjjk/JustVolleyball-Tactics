extends Node
var ctl
var game
var roster := []
var report: FileAccess
var scenario := ""
var tick := -1
var done := false
var test_seed := 137
var first_hint := -1
var last_text := ""
var was_preparing := false
var confirmed := false
var peak := 0.0
var released := -1
var nearest := INF
var start_pos := Vector3.ZERO

func _ready():
	if DisplayServer.get_name() != "headless": return
	if ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	for item in OS.get_cmdline_user_args():
		if item.begins_with("--case-"): scenario = item.trim_prefix("--case-")
		if item.begins_with("--test-seed="): test_seed = int(item.get_slice("=", 1))
	if scenario not in FEEDS and scenario not in ["freewing","bailout"]: return
	process_physics_priority = -25
	report = FileAccess.open(OS.get_executable_path().get_base_dir() + "/report.txt", FileAccess.WRITE)
	ctl = get_node("/root/JVFixedSetter")
	call_deferred("start")

func out(value):
	report.store_line(str(value))
	report.flush()

func finish(error := ""):
	if done: return
	done = true
	out("FAIL " + error if error else "TEST OK " + scenario)
	get_tree().quit()

func start():
	var g = get_node("/root/GameConfig")
	if not ctl.active or get_node("/root/Net").in_match:
		finish("requires local 6v6 with mod enabled")
		return
	g.team_size = 6
	g.match_intro = false
	g.instant_replays = false
	g.replay_capture = false
	g.difficulty = 2
	g.court_half_width = 7.6
	g.court_half_length = 13.6
	ctl.preview_on = scenario not in ["safe","freewing"]
	ctl.player_role = "OH1"
	ctl.home_level = 3
	ctl.away_level = 3
	seed(test_seed)
	game = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(game)
	var r = game._rally
	r.rot[1] = 0
	roster.resize(12)
	for p in r.players:
		roster[r.slots[p] + (6 if p.team_side == -1 else 0)] = p
	seed(test_seed)

# Approximate the start of six passes with rounded in-game coordinates.
# No saved inputs or replay data are needed.
const FEEDS := {
	"low": [3,4, Vector3(4.93191,1.50499,8.40789), Vector3(-2.57444,7.94974,-3.81998),
		[-1.57,0.44,4.09,2.03,0.04,0.80,-4.52,8.03,5.22,9.08,-0.11,9.96]],
	"cross": [2,2, Vector3(4.90732,1.73804,9.76071), Vector3(-2.93951,7.95101,-5.01703),
		[-7.61,7.25,1.58,1.87,4.90,10.87,-2.86,1.72,-2.51,8.47,0.00,8.83]],
	"wing": [2,4, Vector3(7.30071,1.77739,4.85787), Vector3(-3.24606,8.96383,-1.54846),
		[-3.23,4.86,1.67,2.12,-4.26,7.99,-1.16,1.84,7.70,5.33,0.05,9.98]],
	"short": [2,4, Vector3(4.31862,1.75619,7.35757), Vector3(-2.48006,7.69023,-4.01477),
		[-2.75,0.44,0.96,1.86,-4.87,8.39,-2.53,1.67,4.62,8.48,-0.23,9.99]],
	"safe": [3,4, Vector3(2.73462,1.50150,8.39382), Vector3(-0.01175,7.95190,-4.36623),
		[-3.70,2.66,1.94,2.14,0.76,1.34,-4.68,8.03,3.30,9.09,0.16,10.41]],
	"call": [2,4, Vector3(3.64584,1.85904,7.18906), Vector3(-1.42331,8.69610,-2.89924),
		[-5.28,4.65,1.43,1.80,-4.61,8.29,-1.93,1.59,3.92,7.67,-0.08,9.96]]
}

func launch(r):
	tick = 0
	var team = ctl.teams[1]
	var entry = FEEDS[feed_name()]
	for rot in 6:
		r.rot[1] = rot
		team.sync(r)
		if team.zones[team.setter] == entry[0]: break
	var contact: int = entry[1]
	var pos: Array = entry[4]
	for i in 6:
		var p = roster[i]
		p.global_position = Vector3(pos[2*i], 0, pos[2*i+1])
		p.velocity = Vector3.ZERO
		p.touch_barred_self = i == contact
		if p.is_bot:
			var ai = r.bots[p]
			ai._think_timer = 0.0
			ai._react_delay = 0.0
			ai._awaiting_serve = false
			ai._serving = false
			ai._attacking = false
			ai._quick_armed = false
			ai._parked = false
	if scenario == "freewing": game.player.global_position = Vector3(-5.2,0,2.8)
	serve_pass(r, roster[contact], 1)
	if scenario == "wing": check_buttons(r,team.setter)

# Isolate the takeoff button transition on a spare brain, leaving the real
# physics test untouched. A competing swing must never win an armed set.
func check_buttons(r, s: Player):
	var ai = r.bots[s].get_script().new()
	ai.match_node = game
	ai.net_node = ctl._net
	ai.member = s
	ai.fixed_setter = s
	ai.plan = ctl.teams[1]
	ai._jump_pass = r.ball.strike_seq
	ai._jump_stage = ai.JumpSet.WAIT
	var input := PlayerInput.new()
	input.jump_released = true
	input.contact_pressed = true
	ai._jump_contact(input,s,r.ball,1)
	if input.contact_pressed or not input.set_pressed or input.set_auto or input.set_released:
		finish("swing overrode the set")
	input = PlayerInput.new()
	input.contact_released = true
	input.set_pressed = true
	ai._jump_contact(input,s,r.ball,1)
	if input.contact_released or input.set_pressed: finish("duplicate press or stale swing release")

func _physics_process(_dt):
	if done or not is_instance_valid(game): return
	var r = game._rally
	if tick == -1:
		if r.live and r.serve_done and r.serve_crossed and game._phase == 4 and r.ball.global_position.z < -0.65:
			launch(r)
		return
	tick += 1
	var team = ctl.teams[1]
	var s: Player = team.setter
	if released >= 0:
		var age := tick - released
		if scenario == "bailout":
			game.player.global_position = start_pos.move_toward(Vector3(-10,0,13.0), age * 0.10)
			if age > 60 and team.pin_set >= 0: finish("stranded outside still owns the set")
			elif r.touch_count == 3:
				out(["rescue",age,team.roles.get(r.last_toucher),r.last_touch_kind])
				finish("" if r.touch_side == 1 and r.last_toucher.is_bot else "missing CPU rescue")
			elif not r.live or age > 150: finish("set dropped after withdrawal")
			return
		if r.touch_count != 2 or not r.live or team.pin_set != r.ball.strike_seq:
			finish("lost personal set during approach")
			return
		# Follow a wide run in from outside the sideline, leaving jump and
		# hit buttons untouched. The other eleven players still play normally.
		var deep := Vector3(-6.7,0,5.9) if scenario == "freewing" else Vector3(-8.8,0,5.9)
		var turn := 32 if scenario == "freewing" else 14
		if age <= turn:
			game.player.global_position = start_pos.lerp(deep, float(age) / turn)
		else:
			game.player.global_position = deep.lerp(Vector3(-5.4,0,2.25), minf(1.0, float(age-turn) / 50))
		var mb: Player = team.middle
		nearest = minf(nearest, team.gap(mb.global_position, game.player.global_position))
		if r.bots[mb]._attacking or mb.global_position.y > 0.15 or nearest < 1.2:
			finish("middle entered the human approach")
		elif age == 85:
			out(["pin",age,nearest,mb.global_position,team.pin_point])
			finish()
		return
	peak = maxf(peak,s.global_position.y)
	if tick == 12 and scenario in ["wing","call","bailout"]:
		request()
		if team.caller != game.player or not ctl._notice.visible: finish("X request")
	if tick == 36 and scenario in ["wing","bailout"]:
		game.player.global_position = Vector3(-8.80,0,4.52)
	if tick == 36 and scenario == "safe":
		game.player.global_position = Vector3(-6.52,0,7.13)
	if scenario in ["safe","freewing"] and (ctl._preview_label.visible or ctl._target != null):
		finish("preview disabled")
	if done: return
	# A standing set can change from tentative to confirmed by color alone.
	if ctl._preview_label.visible and (last_text != ctl._preview_label.text or was_preparing != ctl._preparing):
		if first_hint < 0: first_hint = tick
		last_text = ctl._preview_label.text
		was_preparing = ctl._preparing
		var tint: Color = ctl._preview_label.get_theme_color("font_color")
		out(["hint",tick,last_text,tint.to_html(false)])
		if was_preparing:
			if team._set_started == r.ball.strike_seq or ctl._notice.visible or ctl._target != game.player:
				finish("cue must not commit or stack with the X notice")
			if last_text != "4 号位" or tint != Color("ffda76") or ctl._preview_label.get_theme_font_size("font_size") < 29:
				finish("missing personal lane or emphasis")
			if scenario == "low" and team.caller == null:
				request()
				if team.caller != game.player or ctl._notice.visible or ctl._preview_label.text != "4 号位":
					finish("allow X without stacking a notice")
		elif ctl._target == game.player:
			if last_text not in ["4 号位","跳传 · 4 号位"] or tint != Color("76efd0"):
				finish("personal preview must be green and show only the lane and jump")
			confirmed = true
	if not r.live or tick > 130:
		finish("missed second ball")
	elif r.touch_count == 2:
		out(["touch",tick,r.last_touch_kind,peak,r.ball.vel,tick-first_hint if first_hint >= 0 else -1])
		if r.last_toucher != s or r.last_touch_kind != 2:
			finish("miss or accidental spike")
			return
		if scenario == "safe" and (peak < 0.5 or r.ball.vel.y > 9.5): finish("lost middle jump quick")
		if scenario in ["low","short","cross"] and peak > 0.05: finish("unsafe takeoff")
		if scenario in ["low","short","wing","call"]:
			if first_hint < 0 or tick-first_hint < 40 or not confirmed: finish("late or unconfirmed approach cue")
			if r.ball.vel.y < 9.0: finish("unexpected low ball to human")
		if scenario in ["wing","call"]:
			if peak < 0.5 or last_text != "跳传 · 4 号位" or ctl._notice.visible: finish("jump call feedback")
			var eta: float = r.bots[s]._time_to_height(r.ball,4.35)
			var target := Vector3(-5.244,0,1.85)
			var error: float = team.gap(target,r.ball.global_position+r.ball.vel*eta)
			out(["high set",eta,error])
			if not is_finite(eta) or eta < 1.25 or error > 1.0: finish("unreachable wing")
		if scenario in ["wing","freewing","bailout"] and not done:
			if team.pin_set != r.ball.strike_seq: finish("outside set was not reserved")
			released = tick
			start_pos = game.player.global_position
			return
		finish()

func feed_name() -> String:
	return "wing" if scenario in ["freewing","bailout"] else scenario

func request():
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_X
	ctl._input(key)

func serve_pass(r, first: Player, side: int) -> void:
	var b = r.ball
	seed(test_seed)
	r.serve_received = true
	r.serve_crossed = true
	r.serve_attack_window = false
	r.prev_ball_side = side
	r.serve_side = -side
	r.touch_count = 1
	r.touch_side = side
	r.last_touch_side = side
	r.last_touch_kind = 1
	r.last_toucher = first
	r.team_last_toucher[side] = first
	r.touch_lock = 0.0
	b.hit_by = first
	b.strike_source = first
	b.last_hit_kind = 1
	b.global_position = FEEDS[feed_name()][2]
	b.vel = FEEDS[feed_name()][3]
	b.strike_seq += 1
	b.dive_g = 1.0
	b.float_serve = false
	b.curve = 0
	b.frozen = false
	b.hitstop_left = 0.0
	b._pending_hitstop = 0.0
	b.spike_lock = 0
	ctl._physics_process(0.016)
