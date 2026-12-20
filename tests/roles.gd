extends Node
# Role integration tests in the lab copy. Position a local keyboard player but
# never give that player a bot. Tests provide no attack or set input for them.
var ctl
var game
var human: Player
var role := ""
var rotation := 0
var random_seed := 137
var report: FileAccess
var ticks := 0
var feed := -1
var done := false
var failed := false
var yielded := false
var opened := false
var setter_called := false
var minimum := INF
var original_slots := {}
var request_test := false
var quick_test := false
var service_checked := false
var fast_started := false
var release := -1
var preview_frame := -1
var rear_lane := 0
var drill_lane := 0
var drill_side := 1
var runner: Player
var launch_tick := -1
var legal := false
var stationary := {}

func _ready():
	if DisplayServer.get_name() != "headless": return
	if ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	for arg in OS.get_cmdline_user_args():
		if arg == "--test-call": request_test = true
		if arg == "--test-quick": quick_test = true
		if arg.begins_with("--back-lane="): drill_lane = int(arg.get_slice("=",1))
		if arg == "--test-mirror": drill_side = -1
		if arg.begins_with("--test-role="): role = arg.get_slice("=",1)
		if arg.begins_with("--setter-rot="): rotation = int(arg.get_slice("=",1))
		if arg.begins_with("--test-seed="): random_seed = int(arg.get_slice("=",1))
	if role not in ["S","OP","OH1","MB1"]: return
	report = FileAccess.open(OS.get_executable_path().get_base_dir()+"/report.txt",FileAccess.WRITE)
	process_physics_priority = -25
	ctl = get_node("/root/JVFixedSetter")
	call_deferred("start")

func out(line):
	report.store_line(str(line))
	report.flush()

func check(ok: bool, name: String):
	if not ok: failed = true
	out(("PASS " if ok else "FAIL ") + name)

func finish():
	if done: return
	done = true
	out("FAIL role checks" if failed else "TEST OK roles")
	get_tree().quit()

func start():
	var g = get_node("/root/GameConfig")
	g.team_size = 6
	g.match_intro = false
	g.instant_replays = false
	g.difficulty = 2
	g.replay_capture = false
	g.court_half_width = 7.6
	g.court_half_length = 13.6
	if drill_lane: g.attack_line = true
	ctl.player_role = role
	if request_test:
		ctl.home_level = 2
		ctl.away_level = 3
	if quick_test or drill_lane: ctl.home_level = 3
	if drill_lane and not request_test: ctl.away_level = 3
	seed(random_seed)
	game = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(game)
	human = game.player
	original_slots = game._rally.slots.duplicate()
	# Use the same CPU serve for each scenario. Apply the requested rotation
	# at the start of the drill, including the keyboard player's service turn.
	game._rally.rot[1] = 0
	seed(random_seed)

func valid_lineup(team, r) -> bool:
	var zones := {}
	var keys := {}
	var unique := {}
	for p in team.players:
		if original_slots[p] != r.slots[p]: return false
		if team.zones[p] != [4,3,2,5,6,1][r.court_slot(p)]: return false
		var tag: String = team.roles[p]
		var base: int = team.bases[p]
		var expected := 2 if team.front(p) else 1
		if tag.begins_with("OH"): expected = 4 if team.front(p) else 6
		if tag.begins_with("MB"): expected = 3 if team.front(p) else 5
		if expected != base: return false
		var i = ctl._subjects.find(p)
		if i < 0 or ctl._markers[i].text != tag: return false
		if p.is_bot and (r.bots[p].plan != team or not r.bots[p]._local_roster(p)): return false
		zones[team.zones[p]] = true
		keys[base] = true
		unique[tag] = true
	return zones.size() == 6 and keys.size() == 6 and unique.size() == 6 and team.front(team.setter) != team.front(team.opposite)

func verify(r):
	check(human != null and not human.is_bot and not r.bots.has(human) and game._is_local_human(human), "keyboard player retained")
	check(ctl._brains.size() == 11 and ctl.teams.size() == 2, "local full teams attached")
	if failed: return
	var home = ctl.teams[1]
	var away = ctl.teams[-1]
	check(home.chosen_player == human and home.roles[human] == role, "selected role " + role)
	check(home.announce.is_valid() and not away.announce.is_valid(), "only local team has preview callback")
	check(away.chosen_player == null and away.setter == away.players[1] and away.setter.is_bot, "CPU team keeps automatic roles")
	if request_test:
		check(r.bots.values().all(func(ai):return ai.level == (ctl.home_level if ai.member.team_side == human.team_side else ctl.away_level)), "levels follow first player")
	check((home.setter == human) == (role == "S") and (home.opposite == human) == (role == "OP"), "setter and opposite identities")
	var lineup = home.roles.duplicate()
	var good := true
	var initial = r.rot.duplicate()
	var seen := {}
	for i in 6:
		r.rot[1] = i
		r.rot[-1] = 5-i
		ctl._physics_process(0.016)
		good = good and home.roles == lineup and valid_lineup(home,r) and valid_lineup(away,r)
		seen[home.zones[human]] = true
	r.rot[1] = initial[1]
	r.rot[-1] = initial[-1]
	ctl._physics_process(0.016)
	check(good and seen.size() == 6, "six rotations with opposite pairs, fixed roles and original slots")
	check(ctl.attributes.profiles.size() == 12 and r.players.all(func(q):return ctl.attributes.profiles[q] == ctl.attributes.profile(ctl.teams[q.team_side].roles[q])), "12 stable role profiles")
	var k := InputEventKey.new()
	k.pressed = true
	k.keycode = KEY_F7
	ctl._input(k)
	check(not ctl.active and r.bots.values().all(func(ai):return not ai._local_roster(ai.member)), "F7 disables custom logic")
	if request_test:
		check(r.bots.values().all(func(ai):return ai._boost == 0 and is_equal_approx(ai.think_mult, 0.7)), "no lingering difficulty multiplier")
	ctl._input(k)
	check(ctl.active and ctl.teams[1].roles == lineup, "F7 restores the same lineup")
	ctl._detach()
	ctl._attach(game)
	check(ctl.teams[1].roles == lineup and r.bots.size() == 11 and not r.bots.has(human), "reattach keeps human control")
	out(["roles",role,home.players.map(func(q):return home.roles[q])])

# A high pass from deep left. S plays it except when S made the dig.
# For S and OP no buttons are pressed. Measure whether the ball reaches
# the keyboard player without a bot taking the second contact.
func launch(r):
	r.rot[1] = rotation
	ctl._physics_process(0.016)
	var home = ctl.teams[1]
	out(["rotation",rotation,home.zones[human],home.bases[human]])
	var b = r.ball
	var first: Player = home.setter if role == "OP" and not request_test else home.bases.find_key(5)
	if first == human: first = home.bases.find_key(6)
	var spot := Vector3(1.24,0,2.45)
	for p in home.players:
		p.global_position = home.defense(p,7.6,13.6,0,0)
		p.velocity = Vector3.ZERO
		p.touch_barred_self = p == first
		if p.is_bot:
			var ai = r.bots[p]
			ai._think_timer = 0.0
			ai._react_delay = 0.0
			ai._awaiting_serve = false
			ai._serving = false
			ai._attacking = false
			ai._quick_armed = false
			ai._second_ball_roll = false
			ai._parked = false
	first.global_position = Vector3(-3.8,0,7.2)
	if quick_test:
		home.middle.global_position = Vector3(-1.3,0,1.8)
		var away = ctl.teams[-1]
		for p in away.players:
			p.global_position = Vector3(-5.4 if p.global_position.x < 0 else 5.4,0,-1 if away.front(p) else -9)
			p.velocity = Vector3.ZERO
	if role == "S" or (role == "OP" and not request_test):
		human.global_position = spot
	else:
		home.setter.global_position = spot
		if home.front(human):
			human.global_position = Vector3(home._attack_x(human,7.6,0),0,2.0)
	serve_pass(r,first,1)
	var alt: Player = home.bases.find_key(6)
	if alt == first or alt == human: alt = home.bases.find_key(1)
	if alt == first or alt == human: alt = home.middle
	var ai = r.bots[alt]
	if role == "S" or (role == "OP" and not request_test):
		check(ai._second_ball(alt,human,spot,0.6) == human and home.organizer(r) == human, "stock human call opens lanes")
		home.clear()
		check(ai._second_ball(alt,alt,spot,0.6) == human and home.organizer(r) == human, "human can organize the high pass")
		check(ai._second_ball(alt,alt,Vector3(-5.0,0,8.0),0.16) == alt and home.organizer(r) != human, "urgent handoff to CPU")
		home.clear()
	if role != "S" and home.front(human):
		# For the attacking OP check, move the first touch and its double-hit
		# restriction off S together. Restore both for the relief-setter play.
		r.last_toucher = first if first != home.setter else home.bases.find_key(5)
		first.touch_barred_self = false
		r.last_toucher.touch_barred_self = true
		var saved := human.global_position
		human.global_position = Vector3(home._attack_x(human,7.6,0),0,2.0)
		home.second(r,alt,spot,0.65,true)
		var choice = home.hitter(r,home.setter,alt,0.65,7.6,0.0)
		if choice != human:
			out(["attack",home.roles.get(choice),home.roles.get(home.owner),home.roles.get(home.organizer(r)),home.roles.get(home._passer),home.roles.get(home._last_hitter),home.mobile(home.setter),home.mobile(human),human.global_position,home._attack_x(human,7.6,0),home.setter.sitting,home.setter.touch_barred_self])
		check(choice == human, "ready player is a front-row hitting option")
		if request_test:
			home._last_hitter = human
			check(home.hitter(r,home.setter,alt,0.65,7.6,0.0) != human, "no repeat preference before call")
			var key := InputEventKey.new()
			key.pressed = true
			key.keycode = KEY_X
			get_viewport().push_input(key, true)
			check(home.caller == human and ctl.teams[-1].caller == null, "X requests only on local team")
			check(ctl._notice.visible and ctl._notice.text.contains("已要球"), "visible confirmation")
			check(home.hitter(r,home.setter,alt,0.65,7.6,0.0) == human, "call overrides previous hitter")
			var meeting: Vector3 = home._meeting
			home._meeting = Vector3(0,0,5.2)
			home.preview_set(r,home.setter,human,false,7.6,0.0)
			check(ctl._target == human and ctl._preview_label.text == "%d 号位" % home.bases[human], "off-net adjustment preview")
			ctl._clear_preview()
			if role == "OP":
				home._meeting = Vector3(-3.0,0,2.1)
				home.preview_set(r,home.setter,human,false,7.6,0.0)
				check(ctl._preview_label.text == "2 号位", "right pin on a left pass")
				ctl._clear_preview()
			home._meeting = meeting
			ctl.preview_on = false
			home.preview_set(r,home.setter,human,false,7.6,0.0)
			check(ctl._target == null and not ctl._preview_label.visible, "preview off leaves calls intact")
			ctl.preview_on = true
			if role == "OH1":
				var wide := true
				for approach in [Vector2(-8.52,5.79),Vector2(-8.34,6.74),Vector2(-7.47,5.64),Vector2(-10.05,5.2),Vector2(-10.27,5.69),Vector2(-8.86,5.31),Vector2(-8.29,5.88),Vector2(-8.61,5.68)]:
					human.global_position = Vector3(approach.x,0,approach.y)
					wide = wide and home.hitter(r,home.setter,alt,0.45,7.6,0.0) == human
				check(wide, "wide OH approaches remain eligible")
			home._call_until = Engine.get_physics_frames() - 1
			home.sync(r)
			check(home.caller == null and home.call_result == "expired", "expired request cleared")
			ctl._input(key)
			human.global_position = Vector3(0,0,10)
			check(home.hitter(r,home.setter,alt,0.65,7.6,0.0) != human, "do not force a set to a stranded caller")
			home.start_set(r,home.setter,7.6,0.0,alt)
			check(home._called_by == null and home._declined == "far" and home.call_for_set(human,r) == "late", "out of range and too late to redirect")
			b.strike_seq += 1
			if role == "OH1":
				# If S dug, a covering OP can set to the same wide approach.
				home.cancel_call()
				human.global_position = Vector3(-8.61,0,5.68)
				r.last_toucher = home.setter
				var op: Player = home.opposite
				home.second(r,op,op.global_position,0.65,false,true)
				ctl._input(key)
				home.start_set(r,op,7.6,0.0,alt)
				check(home._called_by == op and home.call_for_set(human,r) == "target", "covering OP honors a call and a repeat keeps the target")
				r.last_toucher = first
				b.strike_seq += 1
			key.keycode = KEY_F7
			ctl._announce(home.setter,human,home.bases[human],"high")
			ctl._input(key)
			check(ctl._target == null and not ctl._preview_label.visible, "F7 clears preview immediately")
			key.keycode = KEY_X
			ctl._input(key)
			check(home.caller == null, "F7 clears call, disabled X ignored")
			key.keycode = KEY_F7
			ctl._input(key)
			key.keycode = KEY_X
			human.global_position = saved
			r.touch_side = -1
			r.touch_count = 3
			get_viewport().push_input(key, true)
			check(home.caller == human, "pre-call during opponent attack")
			r.touch_side = 1
			r.touch_count = 1
			home.sync(r)
			check(home.caller == human and home._call_strike == b.strike_seq, "call bound to first touch")
		human.global_position = saved
		if request_test and role == "OH1": human.global_position = Vector3(-10.05,0,5.2)
		r.last_toucher.touch_barred_self = false
		first.touch_barred_self = true
		r.last_toucher = first
		home.clear()
	if request_test and (role == "S" or not home.front(human)):
		var key := InputEventKey.new()
		key.pressed = true
		key.keycode = KEY_X
		if role in ["OH1","OP"]:
			rear_lane = drill_lane if drill_lane else (3 if role == "OH1" else 2)
			home.back_enabled = false
			check(home.call_for_set(human,r) == "back", "disabled back attack")
			home.back_enabled = true
			human.global_position = Vector3(0,0,2.0)
			get_viewport().push_input(key, true)
			check(home.caller == null and ctl._notice.text.contains("进攻线后"), "no request inside attack line")
			human.global_position = home.rear_point(rear_lane,7.6,0)
			if rear_lane == 3:
				human.global_position.x = -5.2
				check(home.rear_lane(human) == 3, "left-side OH still calls the pipe")
			get_viewport().push_input(key, true)
			check(home.caller == human and home.called_lane == rear_lane and ctl._notice.text == "已要球", "rear X locks route")
			human.global_position = home.rear_point(rear_lane,7.6,0)
		else:
			get_viewport().push_input(key, true)
			check(ctl._notice.text.contains("二传" if role == "S" else "后排") and home.caller == null, "reject setter or back middle")
	if role == "S":
		r.last_toucher = human
		var near: Vector3 = home.opposite.global_position
		check(ai._second_ball(alt,alt,near,0.5) == home.opposite, "OP covers a human setter dig")
		r.last_toucher = first
	home.clear()
	feed = 0

func _physics_process(_dt):
	if done or not is_instance_valid(game): return
	ticks += 1
	var r = game._rally
	if ticks == 50:
		verify(r)
		# Use the second team service to exercise the native jump float.
		if drill_lane == 2 and not request_test: ctl.teams[1]._serve_count = 1
		if failed: finish()
		return
	if ticks < 51: return
	if feed < 0:
		if not service_checked and (quick_test or (drill_lane == 2 and not request_test)) \
				and r.live and r.serve_done and not r.serve_received and r.last_toucher:
			var p: Player = r.last_toucher
			service_checked = true
			out(["service",p.global_position.y,r.ball.vel.length(),p.last_touch_charge,r.ball.float_serve])
			check(p.is_bot and p.global_position.y > 1.0 and p.last_touch_charge >= 0.85 \
					and r.ball.vel.length() > 26.0 and r.ball.float_serve == (drill_lane == 2), "charged jump drive or native jump float")
		if r.live and r.serve_done and r.serve_crossed and game._phase == 4 and r.ball.global_position.z < -0.65:
			# Take only a standing lineup. The server or a teammate can still
			# be on the floor after contact in the previous phase.
			for p in ctl.teams[drill_side].players:
				if p.knocked() or p.diving() or p.getting_up() or p.sitting: return
			if quick_test or (drill_lane == 2 and not request_test):
				check(service_checked, "master serve observed before drill")
			if drill_lane and not request_test: launch_rear(r)
			else: launch(r)
		return
	feed += 1
	if drill_lane and not request_test:
		observe_rear(r)
		return
	var team = ctl.teams[1]
	var b = r.ball
	if r.touch_count == 1 and r.touch_side == 1:
		if preview_frame < 0 and ctl._preview_label.visible:
			preview_frame = feed
			out(["preview",feed,ctl._preview_label.text])
			check(absf(ctl._preview_label.get_rect().get_center().x - get_viewport().get_visible_rect().size.x * 0.5) < 2.0, "preview below the center of the scoreboard")
			if quick_test:
				check(ctl._target == team.middle and ctl._preview_label.text == "跳传 · 3 号位", "quick preview identifies the CPU middle")
			elif rear_lane:
				check(ctl._target == human and ctl._preview_label.text == ("后二" if rear_lane == 2 else "后三"), "called rear preview and jump cue")
			elif request_test and team.front(human) and role != "S":
				check(ctl._target == human and ctl._preview_label.text == "%d 号位" % team.bases[human], "human call preview invites the approach and keeps normal tempo")
		if team.organizer(r) == human:
			yielded = true
			if team.outside.is_bot and r.bots[team.outside]._shape == 1: opened = true
		if team.setter_has_ball(r): setter_called = true
	if quick_test:
		var ai = r.bots[team.setter]
		if ai._fast_pass >= 0: fast_started = true
		if r.touch_count == 2 and release < 0:
			release = feed
			check(preview_frame >= 0 and release - preview_frame >= 12 and ctl._target == team.middle, "preview leads quick by at least 12 ticks and survives release")
			out(["jump set",feed,team.setter.global_position.y,b.global_position.y])
			check(team.setter.global_position.y > 0.5 and feed < 100, "Master S sets in the air before the standing contact")
			out(["tempo",fast_started,feed,b.vel,team.roles.get(ai._hitter),team.middle.global_position])
			check(fast_started and setter_called and r.last_toucher == team.setter and b.vel.y < 9.9, "S delivers a lower set")
		if r.touch_count == 3 or not r.live or feed > 220:
			check(ctl._target == null and not ctl._preview_label.visible and not ctl._arrow.visible, "third touch or dead ball clears preview")
			out(["finish",feed-release,team.roles.get(r.last_toucher),r.last_touch_kind])
			check(release >= 0 and feed-release < 88 and r.last_toucher == team.middle and r.last_touch_kind == 3, "MB spikes the fast set")
			finish()
		return
	if role == "S" or (role == "OP" and not request_test):
		if b.vel.y < 0.0 and b.global_position.y <= 2.3:
			minimum = minf(minimum,team.gap(human.global_position,b.global_position))
		if minimum < 0.9 or not r.live or r.touch_count != 1 or feed > 138:
			out(["human",role,feed,yielded,opened,minimum,r.slots.get(r.last_toucher,-1)])
			check(yielded and opened and minimum < 0.9 and (r.touch_count == 1 or r.last_toucher == human), "CPU yields to keyboard player and OH opens")
			finish()
	elif r.touch_count == 2 or not r.live or feed > 138:
		check(setter_called and r.touch_count == 2 and r.last_toucher == team.setter, "CPU setter completes the second contact")
		if (team.front(human) or rear_lane) and r.touch_count == 2:
			if request_test:
				check(preview_frame >= 0 and feed - preview_frame >= 40 and ctl._target == human, "approach cue at least 40 ticks before a clean called set")
				team.sync(r)
				check(r.last_touch_kind == 2 and (team.call_result == "sent" or ctl._sent_id == b.strike_seq), "call confirmed at contact")
				check(team.caller == null and team.call_for_set(human,r) == "late", "one pass only, no late request")
			var eta: float = r.bots[team.setter]._time_to_height(b,4.35)
			var target := Vector3(-5.244,0,1.85) if request_test and role == "OH1" and not rear_lane else human.global_position
			var error: float = team.gap(target, b.global_position + b.vel * eta)
			out(["set",eta,error])
			if rear_lane:
				var projected: Vector3 = b.global_position + b.vel * eta - 0.5 * Ball.PHYS.gravity * eta * eta * Vector3.UP
				out(["rear set",team.back_lane,projected,team.back_point,ctl._preview_label.text])
				check(team.back_target == human and team.back_set == b.strike_seq and (b.global_position+b.vel*eta).z > 4.9 and error < 1.3, "set reaches caller safely behind the line")
				check(not ctl._notice.visible and ctl._preview_label.text.trim_prefix("跳传 · ") == ctl.REAR[rear_lane], "sent feedback retains route")
			check(eta > 0.0 and error < 2.4 and b.vel.y > 0.0, "live set reaches selected attacker at jump height")
		out(["human",role,feed,team.front(human),human.global_position,b.global_position,b.vel,setter_called,team.roles.get(r.last_toucher)])
		finish()

func serve_pass(r, first: Player, side: int) -> void:
	var b = r.ball
	seed(random_seed)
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
	b.global_position = Vector3(-3.9*side,1.17,6.9*side)
	b.vel = Vector3(3.1*side,9.4,-2.68*side)
	b.strike_seq += 1
	b.dive_g = 1.0
	b.float_serve = false
	b.curve = 0
	b.frozen = false
	b.hitstop_left = 0.0
	b._pending_hitstop = 0.0
	b.spike_lock = 0
	ctl._physics_process(0.016)

# Mirror the stationary human first passer as well as the opposing block.
# Both stay in place until commitment. The setter and runner are unrestricted.
func launch_rear(r):
	var side := drill_side
	var team = ctl.teams[side]
	for rot in 6:
		r.rot[side] = rot
		team.sync(r)
		if team.front(team.setter) and (side == -1 or team.middle == human): break
	ctl._physics_process(0.016)
	var first: Player = team.middle
	runner = team.opposite if drill_lane == 2 else team.bases.find_key(6)
	check(runner.is_bot and not team.front(runner) and team.front(team.setter), "back row hitter and front setter")
	runner.jumped.connect(on_takeoff)
	for p in team.players:
		p.global_position = team.defense(p,7.6,13.6,0.0,0.0)
		p.velocity = Vector3.ZERO
		p.touch_barred_self = p == first
		if p.is_bot:
			var ai = r.bots[p]
			ai._think_timer = 0.0
			ai._react_delay = 0.0
			ai._awaiting_serve = false
			ai._serving = false
			ai._attacking = false
			ai._quick_armed = false
			ai._second_ball_roll = false
			ai._parked = false
	first.global_position = Vector3(-3.8*side,0,8.2*side)
	stationary[first] = first.global_position
	team.setter.global_position = Vector3(1.24*side,0,2.45*side)
	team.outside.global_position = Vector3(-5.3*side,0,2.0*side)
	team._last_hitter = team.outside
	var aim: Vector3 = team.rear_point(drill_lane,7.6,0.0)
	runner.global_position = Vector3(aim.x,0,7.24*side)
	for p in ctl.teams[-side].players:
		var lane: int = ctl.teams[-side].bases[p]
		var xs := [-5.24,-1.4,0.4] if drill_lane == 2 else [-5.24,4.5,6.3]
		if lane in [2,3,4]:
			p.global_position = Vector3(xs[lane-2]*side,0,-1.25*side)
			stationary[p] = p.global_position
		else:
			p.global_position = Vector3([5.5,-5.5,0.0][[1,5,6].find(lane)]*side,0,-8.7*side)
		p.velocity = Vector3.ZERO
	out(["drill",side,drill_lane,team.roles[runner],team.zones[runner],team.bases[runner],runner.global_position])
	serve_pass(r,first,side)
	feed = 0

func on_takeoff(_bam: bool):
	launch_tick = feed
	legal = not runner.in_front_zone()
	out(["jump",feed,runner.global_position,legal])

func observe_rear(r):
	var team = ctl.teams[drill_side]
	var b: Ball = r.ball
	if team._set_started != b.strike_seq and r.touch_count == 1:
		for p in stationary:
			p.global_position = stationary[p]
			p.velocity = Vector3.ZERO
	if preview_frame < 0 and team.back_target != null:
		preview_frame = feed
		check(team.back_target == runner and team.back_lane == drill_lane, "CPU selected expected route")
		check(team.caller == null, "autonomous attack without X")
		check((ctl._target == runner and ctl._preview_label.text.trim_prefix("跳传 · ") == ctl.REAR[drill_lane]) if drill_side == 1 else ctl._target == null, "preview only for home team")
		out(["preview",feed,ctl._preview_label.text,team.back_point])
	if r.touch_count == 2 and release < 0:
		release = feed
		var eta: float = r.bots[team.setter]._time_to_height(b,4.35)
		var point := b.global_position + b.vel*eta
		point.y -= 0.5*Ball.PHYS.gravity*eta*eta
		out(["delivery",feed,point,b.vel,team.back_lane])
		check(preview_frame >= 0 and release > preview_frame and r.last_toucher == team.setter and r.last_touch_kind == 2, "real CPU second contact")
		check(team.back_set == b.strike_seq and team.gap(team.back_point,point) < 1.3 and point.z*drill_side > 4.9, "set reachable behind line")
	if r.touch_count == 3 or not r.live or feed > 223:
		out(["third",feed,launch_tick,team.roles.get(r.last_toucher),r.last_touch_kind,runner.global_position,b.global_position,b.vel])
		check(release >= 0 and launch_tick > release and legal, "CPU takes off behind the line after release")
		check(r.touch_count == 3 and r.last_toucher == runner and r.last_touch_kind == 3 and b.vel.z*drill_side < 0, "selected attacker actually spikes the third ball")
		check(team.back_target == null and ctl._target == null and not ctl._preview_label.visible, "clear after third contact")
		finish()
