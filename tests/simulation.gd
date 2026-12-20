extends Node
# Lab only. All 12 players are driven by TeamBot. This script is never installed.
const ITERATIONS := 1000
var m
var ctl
var report: FileAccess
var start_ms := 0
var ticks := 0
var active := {}
var roles := {}
var roster: Array
var local_body: Player
var last_event := -1
var previous_score := ""
var previous_set := 1
var by_team := []
var last_points := []
var last_change := 0.0
var contacts := {}
var first := {}
var set_count := 0
var second_count := 0
var relief_count := 0
var attacks := 0
var left_attacks := 0
var set_changes := 0
var done := false
var decisions := false
var test_seed := 137
var home := 0
var away := 0
var base_level := 2
var live_ticks := 0
var totals := []
var previous_decisions := {}
var pending_shot := -1
var serve_team := -1
var quick_side := -1
var set_tick := -1
var set_side := -1
var low_middle := false
var jump_seq := -1
var rear_runner: Player
var rear_route := 0
var takeoffs := {}
var runs := {}

func jumped(_bam: bool, p: Player):
	takeoffs[p] = [ticks,p.global_position.z * p.team_side,p.in_front_zone()]

	if not is_instance_valid(m) or not m._rally.live: return
	var r = m._rally
	if r.touch_side != p.team_side or r.touch_count != 2 or not r.serve_received: return
	var ai = r.bots[p]
	if not ai._attacking: return
	out("LEAP " + JSON.stringify([ticks, side_index(p), roster.find(p), r.ball.strike_seq,
			ctl.teams[p.team_side].roles[p], Vector2(p.velocity.x,p.velocity.z).length(),
			p.global_position.z * p.team_side, p.in_front_zone(), p.sprinting, p.velocity.y]))

func side_index(p) -> int:
	return 0 if p.team_side == local_body.team_side else 1

func track_contact(r, q):
	var side := side_index(q)
	if set_tick >= 0:
		if r.touch_count == 3 and side == set_side and r.last_touch_kind == 3:
			var team = ctl.teams[q.team_side]
			if q == rear_runner:
				var leap = takeoffs.get(q,[-1,0.0,true])
				out(["rear-hit",ticks,side,rear_route,team.roles[q],leap,q.global_position])
				if leap[0] >= set_tick and not leap[2] and not team.front(q):
					totals[side].rear_hits += 1
					totals[side].lane_hits[rear_route-2] += 1
				elif leap[0] >= set_tick and leap[2]:
					totals[side].rear_line += 1
			if q == team.opposite and team.front(q): totals[side].right += 1
			if q == team.middle:
				totals[side].middle += 1
				if low_middle:
					totals[side].fast_hits += 1
					totals[side].fast_ticks += ticks - set_tick
		set_tick = -1
	if r.touch_count == 2 and r.last_touch_kind == 2 and q == ctl.teams[q.team_side].setter:
		var group = ctl.teams[q.team_side]
		rear_runner = group.back_target
		if rear_runner:
			rear_route = group.back_lane
			totals[side].rear_sets += 1
			totals[side].lane_sets[rear_route-2] += 1
			out(["rear-set",ticks,side,rear_route,group.roles[rear_runner],rear_runner.global_position,r.ball.global_position,r.ball.vel])
		set_tick = ticks
		set_side = side
		low_middle = quick_side == side and r.ball.vel.y < 9.9
		totals[side].sets += 1
		if q.global_position.y > 0.5: totals[side].jump_sets += 1
		out(["set-contact",ticks,side,q.global_position.y,r.ball.global_position.y,r.ball.vel.y,group.zones[q]])
		if low_middle: totals[side].fast_sets += 1
		out(["release",ticks,side,low_middle,r.ball.vel.y])
	quick_side = -1
	if pending_shot >= 0:
		if side != pending_shot:
			totals[side].returns += 1
			if r.last_touch_kind == 5: totals[side].blocks += 1
		pending_shot = -1
	if not r.serve_received and serve_team == -1:
		serve_team = side
		totals[side].serves += 1
		var ai = r.bots[q]
		if q.global_position.y > 0.5:
			if r.ball.float_serve: totals[side].jump_floats += 1
			else: totals[side].jump_drives += 1
		out(["serve",ticks,side,q.global_position.y,r.ball.vel.length(),absf(r.ball.vel.z),r.ball.float_serve,
			ai._serve_jump,ai._serve_run,q.last_touch_charge,q.last_touch_power,r.ball.global_position.y])
	elif serve_team >= 0 and side != serve_team:
		out(["reception",ticks,side,r.last_touch_kind,q.diving(),r.ball.vel.y])
		totals[side].received += 1
		serve_team = -2
	if r.touch_count == 3 and r.last_touch_kind == 3 and r.serve_received:
		out("SHOT " + JSON.stringify([ticks,side,roster.find(q),r.ball.strike_seq,
				ctl.teams[q.team_side].roles[q],r.ball.vel.length(),q.last_touch_power,
				q.last_touch_charge,r.ball.last_hit_momentum,q._spike_light,
				q.global_position.z*q.team_side,r.ball.vel.z*q.team_side]))
		totals[side].shots += 1
		pending_shot = side

func observe_levels(r) -> bool:
	if not r.live or not r.serve_done or m._phase != 4:
		pending_shot = -1
		serve_team = -1
		set_tick = -1
		quick_side = -1
		return true
	live_ticks += 1
	for p in roster:
		var ai = r.bots[p]
		var side := side_index(p)
		# Also count committed runs which never result in a jump or touch.
		# Reading by name keeps the probe usable against v1.3.2.
		if r.touch_count == 2 and p.team_side == r.touch_side and ai._attacking \
				and ai.get("approach_started") and ai.get("approach_seq") == r.ball.strike_seq \
				and runs.get(p,-1) != r.ball.strike_seq:
			runs[p] = r.ball.strike_seq
			if ai.level != 3: return false
			out("RUN " + JSON.stringify([ticks,side,roster.find(p),r.ball.strike_seq,
					ctl.teams[p.team_side].roles[p],ai.get("approach"),ctl.teams[p.team_side].front(p)]))
		if ai._fast_pass >= 0: quick_side = side
		if ai._jump_pass >= 0 and ai._jump_pass != jump_seq and p.global_position.y > 0.35:
			jump_seq = ai._jump_pass
			out(["set-takeoff",ticks,side,jump_seq])
		if ai.level != (home if side == 0 else away) or ai._boost != 0:
			return false
		if previous_decisions.has(p) and ai.decisions > previous_decisions[p]:
			totals[side].cycles += 1
		previous_decisions[p] = ai.decisions
	return true

func out(value):
	report.store_line(str(value))
	report.flush()

func finish(reason: String):
	if done: return
	done = true
	out(reason)
	get_tree().quit()

func _ready():
	if DisplayServer.get_name() != "headless": return
	if ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	var args := OS.get_cmdline_user_args()
	decisions = "--test-decisions" in args
	ten_points = "--test-ten" in args
	if not decisions and "--test-scrimmage" not in args: return
	for arg in args:
		if arg.begins_with("--test-seed="): test_seed = int(arg.get_slice("=", 1))
		if arg.begins_with("--home="): home = int(arg.get_slice("=", 1))
		if arg.begins_with("--away="): away = int(arg.get_slice("=", 1))
		if arg.begins_with("--base="): base_level = int(arg.get_slice("=", 1))
	report = FileAccess.open(OS.get_executable_path().get_base_dir() + "/report.txt", FileAccess.WRITE)
	ctl = get_node("/root/JVFixedSetter")
	call_deferred("start")

func elapsed() -> float:
	return snappedf((Time.get_ticks_msec() - start_ms) * 0.001, 0.01)

func start():
	var g = get_node("/root/GameConfig")
	if not ctl.active or get_node("/root/Net").in_match:
		finish("FAIL requires the offline mod")
		return
	g.team_size = 6
	g.match_intro = false
	g.instant_replays = false
	g.replay_capture = false
	if "--test-attack-line" in OS.get_cmdline_user_args(): g.attack_line = true
	if "--test-no-back" in OS.get_cmdline_user_args(): ctl.back_attacks = false
	out(["rules", "attack_line",g.attack_line,"back_attacks",ctl.back_attacks,"attributes",ctl.attributes_on])
	g.set_points = 10 if ten_points else 7
	g.sets_to_win = 1 if ten_points else 2
	g.court_half_width = 7.6
	g.court_half_length = 13.6
	g.difficulty = base_level
	ctl.home_level = home
	ctl.away_level = away
	for i in 2:
		totals.append({"jump_sets":0,"jump_drives":0,"jump_floats":0,"cycles":0, "serves":0, "received":0, "shots":0, "returns":0, "blocks":0,
				"rear_sets":0, "rear_hits":0, "rear_line":0, "lane_sets":[0,0], "lane_hits":[0,0],
				"sets":0, "right":0, "middle":0, "fast_sets":0, "fast_hits":0, "fast_ticks":0})
	seed(test_seed)
	m = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(m)
	if not ctl._eligible(m) or m._bots.size() != 11:
		finish("FAIL expected a fresh local 6v6")
		return
	local_body = m.player
	ctl._team_reference = local_body
	var r = m._rally
	var bot = load("res://game/bot/team_bot.gd").new()
	bot.apply_difficulty(g.difficulty)
	bot.configure(g.court_half_width, g.court_half_length, r.slots[local_body], 6, 0.0)
	# Adding a bot to the dictionary alone does not release the keyboard slot.
	m._seat_owner.erase(local_body)
	m._spectating = true
	m.player = null
	local_body.is_bot = true
	m._bots[local_body] = bot
	roster = r.players.duplicate()
	for q in roster:
		contacts[q] = 0
		q.jumped.connect(jumped.bind(q))
	if r.bots.size() != 12 or m._is_local_human(local_body) or roster.size() != 12:
		finish("FAIL incomplete CPU roster")
		return
	start_ms = Time.get_ticks_msec()
	out(["ready", test_seed, Engine.physics_ticks_per_second, g.set_points, g.sets_to_win, r.bots.size()])
	seed(test_seed)

# Evaluate the actual tactical functions without stepping the physics engine.
# Four groups per rotation: OP available, OP far, pass well left, too late for OP.
func tactical_reads(r, side: int) -> bool:
	var group = ctl.teams[side]
	var rivals = ctl.teams[-side].players
	var s = group.setter
	var mb = group.middle
	var oh = group.outside
	var op = group.opposite
	var ai = r.bots[s]
	for p in group.players:
		var bot = r.bots[p]
		var before := [bot.think_mult,bot.aim_error_mult,bot._dive_aim_err,bot.power_run_chance,bot._block_react]
		bot._boost = 3
		bot._specialize(p, 1 if p == s else (2 if p == op else 0), false)
		var ok := true
		if p == s: ok = bot.think_mult < before[0] and bot.aim_error_mult < before[1]
		elif p == mb: ok = bot._block_react < before[4]
		elif p == op: ok = bot.power_run_chance > before[3]
		elif group.roles[p].begins_with("OH"): ok = bot._dive_aim_err < before[2]
		bot.think_mult = before[0]
		bot.aim_error_mult = before[1]
		bot._dive_aim_err = before[2]
		bot.power_run_chance = before[3]
		bot._block_react = before[4]
		bot._boost = 0
		if not ok:
			out(["profile",group.roles[p],before])
			return false
	for p in rivals:
		p.global_position = Vector3(-4.6 * side,0,-side * 8.5)
	ai._boost = 3
	var serve: Vector3 = ai._serve_gap(Vector3(0,0,-side * 7.0),rivals,side)
	ai._boost = 0
	if serve.x * side < 3.0 or serve.z * side >= 0.0 or absf(serve.z) >= 13.6: return false
	for p in [mb,oh,op]:
		p.global_position = Vector3(group._attack_x(p,7.6,0.0),0,1.8 * side)
	group.clear()
	group._meeting = Vector3(0.5*side,0,2.0*side)
	rivals[0].global_position = Vector3(-5.1*side,0,-side)
	rivals[1].global_position = Vector3(5.1*side,0,-side)
	if not group.quick_ready(7.6,0.0) or group.read_set(r,0.75,7.6,0.0,3) != mb: return false
	group.clear()
	group._meeting = Vector3(-1.7*side,0,2.0*side)
	rivals[1].global_position = Vector3(-0.5*side,0,-side)
	var open = op if group.front(op) else oh
	if not group.front(op):
		rivals[0].global_position.x = 1.2 * side
	if group.read_set(r,0.75,7.6,0.0,3) != open: return false
	mb.global_position.z = 8.0 * side
	if group.quick_ready(7.6,0.0): return false
	group.clear()
	return true

func bench(r):
	var rng := RandomNumberGenerator.new()
	rng.seed = test_seed
	var n := 0
	var net_checks := 0
	var started := Time.get_ticks_usec()
	for side in [1, -1]:
		for rot in 6:
			r.rot[side] = rot
			ctl._physics_process(1.0 / 60.0)
			if not tactical_reads(r,side):
				out(["side",side,"rotation",rot])
				finish("FAIL role, serve or setter reads")
				return
			var group = ctl.teams[side]
			var op = group.opposite
			var s = group.setter
			var mb = group.middle
			var oh = group.outside
			var ai = r.bots[s]
			var blocker = r.bots[mb]
			var right: Player = s if group.front(s) else op
			mb.global_position = Vector3(0,0,0.8 * side)
			# Both nearby teammates already straddle the hitter. No free lane.
			oh.global_position = Vector3(-0.8 * side,0,0.6 * side)
			right.global_position = Vector3(0.8 * side,0,0.6 * side)
			if is_finite(blocker._seam(0.0,mb,[oh,right])):
				finish("FAIL forced a third body into a closed block")
				return
			net_checks += 1
			for direction in [-1,1]:
				var x: float = direction * 4.45 * side
				right.global_position = Vector3(x,0,0.6 * side)
				oh.global_position = Vector3(-x,0,0.6 * side)
				var lane: float = blocker._seam(x,mb,[oh,right])
				if not is_finite(lane) or absf(lane) > absf(x) or absf(lane - x) < 1.3:
					finish("FAIL no inside shoulder on a wide set")
					return
				net_checks += 1
				# An outward-moving pin is still a step short of the block.
				# Approach from inside on both teams. Do not cross the pin.
				var root := x - signf(x) * 1.1
				right.global_position.x = root
				var saved := right.velocity
				right.velocity = Vector3(signf(x)*2.6,0,0)
				lane = blocker._seam(x,mb,[oh,right],0.55)
				right.velocity = saved
				if not is_finite(lane) or absf(lane) >= absf(root) or absf(lane - x) > 2.04:
					finish("FAIL middle chased around a moving blocker")
					return
				net_checks += 1
				oh.global_position.x = x - 0.8
				right.global_position.x = x + 0.8
				if is_finite(blocker._seam(x,mb,[oh,right],0.55)):
					finish("FAIL forced a third blocker outside on a closed pin")
					return
				net_checks += 1
			var state = {"live":true,"serve_done":true,"touch_side":side,"touch_count":1,
				"ball":{"strike_seq":0},"last_toucher":s}
			for i in ITERATIONS:
				n += 1
				var mode := i % 4
				var eta := 0.12 if mode == 3 else rng.randf_range(0.9, 1.65)
				var x := rng.randf_range(-5.8,-3.2) if mode == 2 else rng.randf_range(-1.7,1.7)
				var spot := Vector3(x * side,0,side * rng.randf_range(1.65,3.5))
				state.ball.strike_seq = n
				state.last_toucher = oh if mode == 2 else s
				group.clear()
				oh.global_position = Vector3(-5.4 * side,0,3.45 * side)
				mb.global_position = Vector3(1.0 * side,0,2.1 * side)
				s.global_position = spot
				if mode == 2:
					op.global_position = Vector3(5.1 * side,0,3.45 * side)
					if group.second(state,mb,spot,eta,true) != s:
						finish("FAIL missed available setter")
						return
					var target = group.hitter(state,s,oh,eta,7.6,0.0)
					var expected = op if group.front(op) else mb
					var result: Vector3 = group.set_target(target,spot,eta,7.6,0.0)
					if target != expected or result.x * side < 0.6 or not group.front(target):
						finish("FAIL wrong back-set lane at trial " + str(n))
						return
				else:
					var d := rng.randf_range(0.2,2.55) if mode == 0 else rng.randf_range(4.0,5.2)
					if mode == 3: d = rng.randf_range(1.7,2.7)
					op.global_position = spot + Vector3(d * side,0,0)
					var ready: bool = ai._op_can_set(spot,eta)
					var who = group.second(state,mb,spot,eta,false,ready)
					if who != (op if mode == 0 else mb):
						out(["mismatch", n, side, rot, mode, d, eta, ready])
						finish("FAIL incorrect relief call")
						return
	var time_ms := (Time.get_ticks_usec() - started) / 1000.0
	out(["block spacing", net_checks])
	out(["role, serve, middle and pin scenarios",12])
	out(["tactical calls", n, "milliseconds", time_ms, "per second", roundi(n * 1000.0 / maxf(time_ms,0.01))])
	finish("TEST OK decisions")

# Count hands actually up at a spike. Jump height alone can include an
# abandoned block or an unrelated jump. These are observations, not a win rate.
var shots := 0
var middle_up := 0
var middle_close := 0
var unopposed := 0
var neutral_samples := 0
var opposite_targets := 0
var ten_points := false
var rebound_seq := -1
var spread_wings := {}
var wing_frames := 0
var squeezed := 0
var crossings := 0

func waiting_wing(p: Player, ai) -> bool:
	return ai._mode in [ai.MODE_IDLE, ai.MODE_DEFEND] and not ai._attacking \
			and not (p.diving() or p.getting_up() or p.knocked())

func observe_defense(r):
	if not r.serve_received: return
	if r.touch_count == 3 and r.last_touch_kind == 3 and r.ball.strike_seq != last_event:
		var team = ctl.teams[-r.touch_side]
		var wall := 0
		for p in team.players:
			if not team.front(p) or p._block_time <= 0.0 or p.global_position.y < 0.35: continue
			var close := absf(p.global_position.x - r.ball.global_position.x) <= 2.0 and absf(p.global_position.z) < 1.75
			if close: wall += 1
			if p == team.middle:
				middle_up += 1
				if close: middle_close += 1
		shots += 1
		if wall == 0: unopposed += 1
	if r.touch_count != 0 or r.last_touch_kind != 5: return
	# Sample actual positions as well as current targets. Track only pairs
	# that start wide and have not been asked to cover a ball since the block.
	if rebound_seq != r.ball.strike_seq:
		spread_wings.clear()
		rebound_seq = r.ball.strike_seq
	for side in [1, -1]:
		var bases = ctl.teams[side].bases
		var left: Player = bases.find_key(5)
		var right: Player = bases.find_key(1)
		var gap: float = (right.global_position.x - left.global_position.x) * side
		if not spread_wings.has(side): spread_wings[side] = gap > 6.0
		if not waiting_wing(left,r.bots[left]) or not waiting_wing(right,r.bots[right]):
			spread_wings[side] = false
		if spread_wings[side]:
			wing_frames += 1
			if gap < 2.0: squeezed += 1
			if gap < 0.0: crossings += 1
	for p in roster:
		var ai = r.bots[p]
		var zone: int = ai.plan.bases[p]
		if zone not in [1, 5] or not waiting_wing(p,ai): continue
		var wing := 1 if zone == 1 else -1
		neutral_samples += 1
		if ai._move_target.x * p.team_side * wing < -0.5: opposite_targets += 1

func record(r):
	if last_event == r.ball.strike_seq: return
	last_event = r.ball.strike_seq
	var q = r.last_toucher
	if not contacts.has(q): return
	contacts[q] += 1
	track_contact(r,q)
	var team = ctl.teams[q.team_side]
	if r.touch_count == 1 and r.serve_received: first[q.team_side] = q
	if r.touch_count == 2:
		second_count += 1
		if q == team.setter: set_count += 1
		if q == team.opposite and first.get(q.team_side) == team.setter: relief_count += 1
	if r.touch_count == 3:
		attacks += 1
		if q == team.outside and q.global_position.x * q.team_side < -2.5: left_attacks += 1
	out(["play", ticks, roster.find(q), q.team_side, team.zones[team.setter], r.touch_count,
			team.roles[q], team.bases[q], snappedf(q.global_position.x * q.team_side,0.1), r.last_touch_kind, r.serve_received])

func _physics_process(dt):
	if not is_instance_valid(m) or done: return
	ticks += 1
	var r = m._rally
	if decisions:
		# Give the root scene and autoloads time to finish the first frames
		# before running a tight benchmark and asking the game to shut down.
		if ticks < 50: return
		if ctl._brains.size() != 12:
			finish("FAIL cannot attach 12 bots")
			return
		var initial = r.rot.duplicate()
		var points := {}
		for q in roster: points[q] = q.global_position
		bench(r)
		for side in [1, -1]: r.rot[side] = initial[side]
		for q in roster: q.global_position = points[q]
		ctl._physics_process(1.0 / 60.0)
		return
	if not observe_levels(r):
		finish("FAIL difficulty leaked across teams or input calls")
		return
	if r.live and r.serve_done and m._phase == 4:
		if ctl._brains.size() != 12 or not ctl._eligible(m):
			finish("FAIL CPU controller missing in live rally")
			return
		for q in roster:
			if r.bots[q]._think_timer > 0: active[q] = true
			var role = ctl.teams[q.team_side].roles[q]
			if roles.get(q,role) != role:
				finish("FAIL changed a role")
				return
			roles[q] = role
		observe_defense(r)
		record(r)
	var score := str([m._set_number, m._scores[1], m._scores[-1], m._set_wins[1], m._set_wins[-1]])
	if score != previous_score:
		out(["score", ticks, elapsed(), score, "thinking", active.size(), "slot zero touches", contacts[local_body]])
		previous_score = score
	# Side indices swap between sets. Keep the final scores in roster order,
	# independent of whether the native in-game replay log is enabled.
	if previous_set != m._set_number:
		by_team.append(last_points)
		out(["set", previous_set, "points", last_points, "seconds", snappedf(elapsed()-last_change,0.01)])
		last_change = elapsed()
		previous_set = m._set_number
		first.clear()
		set_changes += 1
	if local_body.team_side in [1, -1]:
		last_points = [m._scores[local_body.team_side], m._scores[-local_body.team_side]]
	if m._set_wins.values().max() >= (1 if ten_points else 2) and m._phase in [5,6]:
		by_team.append(last_points)
		out(["set", previous_set, "points", last_points, "seconds", snappedf(elapsed()-last_change,0.01)])
		out(["final", by_team, "real seconds", elapsed(), "engine seconds", snappedf(ticks * dt,0.01),
			"thinking",active.size(),"touches",roster.map(func(q):return contacts[q])])
		out("METRICS " + JSON.stringify({"home":home, "away":away, "base":base_level, "seed":test_seed,
				"attack_line":get_node("/root/GameConfig").attack_line, "back_attacks":ctl.back_attacks,
			"points":by_team, "live_ticks":live_ticks, "teams":totals}))
		out(["S",set_count,"second touches",second_count,"OP after S",relief_count,"left OH",left_attacks,"third touches",attacks])
		out(["unassigned wing pairs", wing_frames, "squeezed", squeezed, "crossed", crossings])
		out(["defense", shots, "MB hands up", middle_up, "near ball", middle_close, "no close block", unopposed,
				"passive neutral wing samples", neutral_samples, "opposite targets", opposite_targets])
		var sets := [1] if ten_points else [2, 3]
		var required := 10 if ten_points else 7
		if by_team.size() not in sets or by_team.any(func(pair): return pair.max() < required or abs(pair[0]-pair[1]) < 2):
			finish("FAIL incomplete set scores")
			return
		if active.size() == 12 and (ten_points or set_changes > 0) and contacts[local_body] > 0 and attacks > 0 and shots > 0:
			finish("TEST OK scrimmage")
		else:
			finish("FAIL match did not exercise the full CPU roster")
	elif ticks > 82000:
		finish("FAIL match stalled")
