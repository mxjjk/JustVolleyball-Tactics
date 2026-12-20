extends Node
# Isolated game-engine scenarios for a middle block, a deflection travelling
# away, two short tips and a playable spike. No file reads from the user's game profile.
var ctl
var game
var roster := []
var report: FileAccess
var scenario := ""
var tick := -1
var done := false
var test_seed := 137
var min_gap := INF
var hit := -1
var hands := false
var top := 0.0
var checked_tip := false

func _ready():
	if DisplayServer.get_name() != "headless": return
	if ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	for item in OS.get_cmdline_user_args():
		if item.begins_with("--case-"): scenario = item.trim_prefix("--case-")
		if item.begins_with("--test-seed="): test_seed = int(item.get_slice("=", 1))
	if scenario not in ["block", "repeat", "rebound", "dig", "tip35", "tip36", "relief"]: return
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
	if scenario == "relief": ctl.player_role = "OH1"
	if scenario.begins_with("tip") or scenario == "relief":
		ctl.home_level = 3
		ctl.away_level = 3
	seed(test_seed)
	game = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(game)
	var r = game._rally
	if scenario not in ["block","repeat"]:
		r.rot[1] = 4
		r.rot[-1] = 5
	roster.resize(12)
	for p in r.players:
		roster[r.slots[p] + (6 if p.team_side == -1 else 0)] = p
	seed(test_seed)

func launch(r):
	var b = r.ball
	var team = ctl.teams[1]
	var block_test := scenario in ["block", "repeat"]
	var rebound := scenario == "rebound"
	var tip := scenario.begins_with("tip")
	var contact := 10 if tip else 7 if block_test else (2 if rebound else 11)
	# The first lineup has a human closing from the left. In the second
	# lineup the back wings defend opposite their original rotation slots.
	var starts := [Vector2(-2.95,0.44),Vector2(3.7,2.12),Vector2(0.59,1.37),
		Vector2(-4.5,3.66),Vector2(4.3,8.0),Vector2(0.02,10.02),
		Vector2(-3.32,-4.09),Vector2(-3.44,-1.38),Vector2(-1.32,-2.28),
		Vector2(3.95,-8.47),Vector2(-4.02,-8.46),Vector2(-0.57,-10.34)]
	if not block_test:
		starts = [Vector2(0,8.4),Vector2(5.05,8.95),Vector2(2.8,0.8),
			Vector2(-4.4,8.0),Vector2(4.3,1.32),Vector2(-3.7,1.95),
			Vector2(2.9,-8.87),Vector2(-2.3,-4.3),Vector2(-0.5,-1.45),
			Vector2(1.0,-8.38),Vector2(-3.45,-8.47),Vector2(4.1,-3.2)]
	if scenario == "relief":
		# Approximate the 6-5 dig with S rotated to 5, MB to 1 and the
		# keyboard OH between them. No replay or profile is required.
		contact = 1
		starts[0] = Vector2(2.2,7.5)
		starts[1] = Vector2(7.6,9.5)
		starts[2] = Vector2(3.6,0.65)
		starts[3] = Vector2(-4.5,7.9)
		starts[4] = Vector2(4.9,1.6)
		starts[5] = Vector2(-1.0,2.15)
		if team.setter != roster[1] or team.zones[team.setter] != 5 or team.bases[roster[3]] != 5:
			finish("unexpected relief rotation")
			return
	elif tip:
		# First frame of each diagonal roll shot, rounded from two local 6v6 points.
		var later := scenario == "tip36"
		starts[0] = Vector2(-5.0,0.45)
		starts[1] = Vector2(4.32,7.97) if later else Vector2(4.56,8.07)
		starts[2] = Vector2(-5.1,9.0)
		starts[3] = Vector2(-3.5,0.74)
		starts[4] = Vector2(4.25,3.1 if later else 2.98)
		starts[5] = Vector2(-0.45,10.2)
		for rot in 6:
			r.rot[1] = rot
			team.sync(r)
			if team.zones[team.setter] == 1: break
		ctl._physics_process(1.0 / 60.0)
	elif roster[0].is_bot or team.middle != roster[2] or team.bases[roster[3]] != 5 \
			or (not block_test and team.bases[roster[1]] != 1):
		finish("unexpected human, middle or defensive wings")
		return
	for i in 12:
		var p = roster[i]
		p.global_position = Vector3(starts[i].x, 0, starts[i].y)
		p.velocity = Vector3.ZERO
		p.touch_barred_self = i == contact and not rebound
		if p.is_bot:
			var ai = r.bots[p]
			ai._think_timer = 0.0
			ai._react_delay = 0.0
			ai._awaiting_serve = false
			ai._serving = false
			ai._attacking = false
			ai._quick_armed = false
			ai._parked = false
	seed(test_seed)
	r.serve_received = true
	r.serve_crossed = true
	r.serve_attack_window = false
	r.touch_count = 2 if block_test else (0 if rebound else 3)
	r.touch_side = 0 if rebound else -1
	r.last_touch_side = 1 if rebound else -1
	r.last_touch_kind = 5 if rebound else r.touch_count
	r.last_toucher = null if rebound else roster[contact]
	r.team_last_toucher[r.last_touch_side] = roster[contact]
	r.touch_lock = 0.0
	b.hit_by = roster[contact]
	b.strike_source = roster[contact]
	b.last_hit_kind = r.last_touch_kind
	if scenario == "relief":
		r.serve_side = -1
		r.touch_count = 1
		r.touch_side = 1
		r.last_touch_side = 1
		r.team_last_toucher[1] = roster[1]
		r.last_touch_kind = 1
		b.last_hit_kind = 1
	if block_test:
		roster[3].velocity = Vector3(0,0,6)
		roster[6].velocity = Vector3(5.9,0,0)
		roster[8].velocity = Vector3(0.77,0,0.77)
		b.global_position = Vector3(-3.13,1.60,-1.38)
		b.vel = Vector3(2.08,10.37,-0.24)
	elif scenario == "relief":
		b.global_position = Vector3(7.57,1.48,8.69)
		b.vel = Vector3(-3.96,7.26,-5.33)
	elif tip:
		b.tip_drop = true
		b.global_position = Vector3(-4.84902,3.968264,-1.795059) if scenario == "tip35" else Vector3(-4.909075,3.977743,-1.865949)
		b.vel = Vector3(10.16689,5.347897,6.035445) if scenario == "tip35" else Vector3(10.21393,5.347897,6.299349)
	elif rebound:
		b.global_position = Vector3(5.1,3.8,-0.15)
		b.vel = Vector3(5.66,2.8,-3.84)
	else:
		b.global_position = Vector3(-4.1,3.6,1.5)
		b.vel = Vector3(2.0,-3.0,14.1)
	r.prev_ball_side = signf(b.global_position.z)
	b.strike_seq += 1
	b.dive_g = 1.0
	b.float_serve = false
	b.curve = 0
	b.frozen = false
	b.hitstop_left = 0
	b._pending_hitstop = 0.0
	b.spike_lock = 0
	ctl._physics_process(1.0 / 60.0)
	if scenario == "repeat":
		# The native brain can still remember takeoff from an earlier set.
		# A new set must be read afresh even when that flag is still raised.
		var mb_ai = r.bots[team.middle]
		mb_ai._block_went = true
		mb_ai._close_seq = b.strike_seq - 2
		mb_ai._close_hitter = roster[6]
	out(["start",scenario,test_seed,team.zones[roster[1]],team.zones[roster[3]]])
	tick = 0

func _physics_process(_delta):
	if done or not is_instance_valid(game): return
	var r = game._rally
	if tick < 0:
		if r.live and r.serve_done and r.serve_crossed and r.ball.global_position.z < -0.65 and game._phase == 4 and ctl._brains.size() == 11:
			launch(r)
		return
	tick += 1
	if scenario == "relief":
		var team = ctl.teams[1]
		if roster[1].global_position.x < 0.0 or roster[3].global_position.x > 0.0:
			finish("passive wings crossed on relief set")
		elif r.touch_count == 2 and r.touch_side == 1 and hit < 0:
			if r.last_toucher != team.opposite or r.last_touch_kind != 2:
				finish("expected OP set")
			hit = tick
		elif r.touch_count == 3 and r.touch_side == 1:
			out(["relief",hit,tick,roster[1].global_position,roster[3].global_position])
			finish("" if hit > 0 and r.last_touch_kind == 3 else "expected spike after relief")
		elif tick > 210 or not r.live: finish("incomplete relief attack")
		return
	if scenario in ["block", "repeat"]:
		check_block(r)
	elif scenario == "rebound":
		check_rebound(r)
	elif scenario.begins_with("tip"):
		var s = ctl.teams[1].setter
		if ctl.teams[1].zones[s] != 1 or s != roster[1] or not s.is_bot:
			finish("expected CPU setter in right back")
			return
		if not checked_tip and r.touch_side == -1:
			var team = ctl.teams[1]
			var target: Vector3 = team.right_tip(r,7.6,0.0)
			if target.is_finite():
				var human = roster[0]
				var previous: Vector3 = human.global_position
				human.global_position = target
				var yields: bool = not team.right_tip(r,7.6,0.0).is_finite()
				human.global_position = previous
				r.ball.tip_drop = false
				var ignores: bool = not team.right_tip(r,7.6,0.0).is_finite()
				r.ball.tip_drop = true
				if not yields or not ignores:
					finish("tip rule overrode human cover or ordinary attack")
					return
				checked_tip = true
		if r.touch_side == 1 and r.touch_count == 1:
			out(["dig", tick, roster.find(r.last_toucher), s.global_position,r.ball.vel])
			finish("" if checked_tip and r.last_toucher == s and r.ball.vel.y > 3.0 else "setter did not lift the tip")
		elif not r.live or tick > 85:
			finish("missed short tip")
	else:
		if r.touch_side == 1 and r.touch_count == 1:
			out(["dig", tick, roster.find(r.last_toucher), roster[3].global_position])
			finish("" if r.last_toucher == roster[3] else "wrong receiver on left")
		elif not r.live or tick > 60:
			finish("left wing failed to play a reachable ball")

func check_block(r):
	var me = roster[0]
	# Only position the simulated human. All 11 bots run their own input.
	var t := maxf(0.0,(tick - 77) / 60.0)
	me.global_position = Vector3(lerpf(-2.95,-1.5,clampf((tick-28) / 14.0,0,1)),
		maxf(0.0,12*t - 12.8*t*t),0.44)
	me.velocity = Vector3.ZERO
	var mb = roster[2]
	if r.touch_side == -1 and r.touch_count == 3 and r.last_touch_kind == 3 and hit < 0:
		hit = tick
		out(["spike",tick,r.ball.global_position,mb.global_position,mb._block_time])
	if hit >= 0:
		top = maxf(top,mb.global_position.y)
		if mb._block_time > 0 and mb.global_position.y > 1.0 \
				and absf(mb.global_position.x) < 1.35 and mb.global_position.z < 1.55:
			hands = true
		if tick >= hit + 12 or not r.live:
			out(["middle",top,hands])
			finish("" if hands else "middle did not get hands up near the attack")
	elif not r.live or tick > 125:
		out(["last contact",r.touch_side,r.touch_count,r.last_touch_kind,roster.find(r.last_toucher),
				"ball",r.ball.global_position,"nearby attackers",roster[6].global_position,roster[8].global_position])
		finish("opposing set never produced a spike")

func check_rebound(r):
	var left = roster[3]
	var right = roster[1]
	min_gap = minf(min_gap, right.global_position.x - left.global_position.x)
	if not r.live or r.touch_count != 0 or r.ball.vel.z >= 0:
		finish("unexpected contact before the outbound sample ended")
		return
	if tick == 45:
		out(["rebound",tick,min_gap,left.global_position,right.global_position])
		finish("" if min_gap > 7.0 and left.global_position.x < -3 and right.global_position.x > 3 else "wings crossed on a block")
