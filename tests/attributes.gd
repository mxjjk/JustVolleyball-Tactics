extends Node
# Deterministic, same input on the native Player in an isolated local match.
# Only the lab executes extra simulation steps or feeds balls manually.
const DT := 1.0 / 60.0
var ctl
var game
var r
var b: Ball
var p: Player
var log_file: FileAccess
var failed := false

func _ready():
	if DisplayServer.get_name() != "headless" or "--test-attributes" not in OS.get_cmdline_user_args(): return
	if ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	log_file = FileAccess.open(OS.get_executable_path().get_base_dir()+"/report.txt", FileAccess.WRITE)
	ctl = get_node("/root/JVFixedSetter")
	call_deferred("start")

func out(line):
	log_file.store_line(str(line))
	log_file.flush()

func check(ok: bool, name: String):
	if not ok: failed = true
	out(("PASS " if ok else "FAIL ") + name)

func prepare(who: Player):
	p = who
	for q in r.players:
		q.global_position = Vector3(-7, 0, q.team_side * 10)
	p.reset_rally_local_state()
	p.clear_action_state()
	p.cancel_knock()
	p.global_position = Vector3(0, 0, 3)
	p.velocity = Vector3.ZERO
	p.dive_cooldown = 0.0
	p.stamina_unlimited = true
	p.touch_barred_self = false
	p.touch_barred = false
	p.set_rally_live(true)
	r.live = true
	r.serve_done = true
	r.serve_received = true
	r.serve_crossed = true
	r.serve_attack_window = false
	r.touch_side = -1
	r.touch_count = 0
	b.global_position = Vector3(-6,8,-7)
	b.vel = Vector3(0,0,0)
	step(PlayerInput.new())

func step(input: PlayerInput):
	ctl.attributes.begin_step()
	p.simulate(input, DT)
	ctl.attributes._physics_process(DT)

func movement(who: Player) -> Array:
	prepare(who)
	var a := PlayerInput.new()
	a.aim = Vector3(0,0,-8)
	a.move = Vector2(0,1)
	for i in 60: step(a)
	var run := p.global_position.z - 3.0
	prepare(who)
	a.move = Vector2.ZERO
	a.jump_held = true
	for i in 48: step(a)
	a.jump_held = false
	a.jump_released = true
	step(a)
	a.jump_released = false
	var launch := p.velocity.y
	var apex := p.global_position.y
	for i in 75:
		step(a)
		apex = maxf(apex,p.global_position.y)
	prepare(who)
	a.jump_held = true
	for i in 48: step(a)
	a.jump_held = false
	a.jump_released = true
	step(a)
	a.jump_released = false
	var perfect := 0
	for i in 75:
		a.block_pressed = i == 3
		step(a)
		if p.block_live() and p.block_say() >= 0.999: perfect += 1
	prepare(who)
	p._start_dive(Vector3(5,0,3))
	for i in 30: step(a)
	var distance := p.global_position.x
	for i in 60: step(a)
	return [run, launch, apex, perfect, distance]

func hit(kind: int) -> Array:
	p.clear_action_state()
	p.reset_rally_local_state()
	p._touch_lock = 0.0
	r.touch_lock = 0.0
	r.live = true
	r.serve_done = true
	r.serve_received = true
	r.serve_side = -1
	r.touch_count = kind - 1
	r.touch_side = 1 if kind > 1 else -1
	r.last_toucher = null
	r.team_last_toucher[1] = null
	p.team_touches = kind - 1
	p.global_position = Vector3(0,2.45,3.4) if kind == 3 else Vector3(0,0,5.5)
	p.velocity = Vector3.ZERO
	b.global_position = p.global_position + Vector3(0,1.3,-0.4)
	b.vel = Vector3(0,-7,3)
	b.frozen = false
	b.spike_lock = 0
	b.hitstop_left = 0.0
	b._pending_hitstop = 0.0
	b.hit_by = null
	b.strike_source = null
	b.strike_seq += 1
	p.aim_point = Vector3(8.4,0,-9) if kind == 3 else Vector3(4.5,0,1.8)
	p._armed_aim = p.aim_point
	seed(56)
	p._do_touch(kind,[0.0,0.65,0.38,0.82][kind],false,Vector2.ZERO,false)
	if b.hit_by != p or b.last_hit_kind != kind:
		check(false,"native touch kind %d" % kind)
		return [0.0,0.0,0.0]
	var v := b.vel
	ctl.attributes._touch(kind,p)
	check(v == b.vel, "strike %d processed once" % kind)
	var height: float = [0.0,1.55,4.35,Ball.PHYS.radius][kind]
	var g: float = Ball.PHYS.gravity
	var t := (v.y + sqrt(maxf(0,v.y*v.y+2*g*(b.global_position.y-height))))/g
	var pos := b.global_position + v*t
	return [absf(v.z),absf(p.aim_point.x-pos.x) if kind != 3 else pos.x,pos.z]

func measure(who: Player, role: String) -> Array:
	var values := movement(who)
	prepare(who)
	values.append(hit(1)[1])
	values.append(hit(2)[1])
	values.append_array(hit(3))
	out([role, values])
	return values

# Exercise a real swing release. Direct _do_touch probes above deliberately
# bypass the charge/approach stage, so they cannot establish CPU parity.
func release_spike(who: Player, bot: bool, mode: int, full: bool) -> Array:
	var saved := who.is_bot
	who.is_bot = bot
	prepare(who)
	p._run_up = 0.0
	p._sprint_ramp = 0.0
	p._air_boost = 0.0
	p._touch_lock = 0.0
	p.global_position = Vector3(0,0,11.8)
	r.touch_lock = 0.0
	r.last_toucher = null
	r.team_last_toucher[1] = null
	r.serve_side = -1
	r.touch_count = 2
	r.touch_side = 1
	p.team_touches = 2
	b.frozen = false
	b.serve_held = false
	b.serve_assist = false
	b.float_serve = false
	b.last_hit_kind = 2
	b.last_hit_momentum = 0.0
	b._pending_momentum = 0.0
	b.last_hit_power = 0.0
	b.hit_by = null
	b.strike_source = null
	b.hitstop_left = 0.0
	b._pending_hitstop = 0.0
	b.spike_lock = 0.0
	var a := PlayerInput.new()
	a.aim = Vector3(0,0,-12)
	a.move = Vector2.ZERO if mode == 0 else Vector2(0,-1)
	a.sprint_held = mode == 2
	a.jump_held = true
	for j in 45: step(a)
	a.jump_held = false
	a.jump_released = true
	step(a)
	a.jump_released = false
	a.move = Vector2.ZERO
	a.sprint_held = false
	for j in 26: step(a)
	# Same contact point and effective charge. The CPU advances its hold
	# timer once more on the release tick in this supported game build.
	p.global_position = Vector3(0,2.9,2.1 - p.velocity.z * DT)
	b.global_position = Vector3(0,4.25,1.68)
	b.vel = Vector3(0,-6,0)
	b.strike_seq += 1
	p.contact_state = 1
	p.hold_time = 0.8 if full else 0.66 - (2.2 * DT if bot else 0.0)
	p._hold_real = p.hold_time
	p.aim_point = a.aim
	seed(56)
	a.contact_released = true
	step(a)
	var actual := [b.hit_by == p and b.last_hit_kind == 3,p.last_touch_charge,
			p.last_touch_power,b.last_hit_power,b.vel,b.last_hit_momentum]
	who.is_bot = saved
	return actual

func compare_swings(team) -> void:
	for who in team.players:
		var speeds := []
		var equal := true
		for full in [false,true]:
			for mode in 3:
				var human := release_spike(who,false,mode,full)
				var cpu := release_spike(who,true,mode,full)
				equal = equal and human[0] and cpu[0] and human[4].distance_to(cpu[4]) < 0.005
				for i in [1,2,3,5]:
					equal = equal and absf(human[i] - cpu[i]) < 0.001
				if full: speeds.append(cpu[4].length())
		out(["swing",team.roles[who],speeds])
		check(equal and speeds[0] < speeds[1] and speeds[1] < speeds[2],
				"same CPU and human release, partial and full, " + team.roles[who])

# The scrimmage checks actual takeoffs. This fixture isolates the choice
# of run, including the hand-off from a hitter to their cover defender.
func check_run_choices(team) -> void:
	var wing: Player = team.roles.find_key("OH2")
	for rotation in 6:
		r.rot[1] = rotation
		team.sync(r)
		if team.outside == wing: break
	prepare(wing)
	r.touch_side = 1
	r.touch_count = 2
	r.last_toucher = team.setter
	r.last_touch_kind = 2
	var bot = r.bots[wing]
	var defender: Player = team.bases.find_key(5)
	var support = r.bots[defender]
	var allies: Array = team.players.duplicate()
	allies.erase(defender)
	b.global_position = Vector3(0,1.75,1.7)
	b.vel = Vector3(-3.25,10.25,0)
	b.strike_seq += 1
	wing.global_position = Vector3(-5.2,0,5.25)
	bot._choose_run(wing,b,1.6)
	check(bot.approach == bot.Approach.SPRINT and team.runner == wing,"clear runway selects sprint")
	wing.global_position = Vector3(-5.2,0,7.7)
	defender.global_position = Vector3(-4.05,0,6.4)
	support._boost = 3
	check(support._pick_receiver(defender,allies,Vector3(-5.2,0,1.7),0.7,2) == wing,
			"cover cannot steal a reserved high set")
	support._home(defender,1.0,true)
	check(absf(support._move_target.x-team.run_x) >= 1.75,"cover leaves approach lane open")
	support._boost = 0
	b.strike_seq += 1
	team.sync(r)
	check(team.runner == null,"one reservation per set")
	defender.global_position = Vector3(-5.2,0,6.4)
	wing.global_position = Vector3(-5.2,0,4.7)
	bot._choose_run(wing,b,1.6)
	check(bot.approach == bot.Approach.STEP,"blocked runway shortens approach")
	defender.global_position = Vector3(-7,0,10)
	wing.stamina_locked = true
	bot._choose_run(wing,b,1.6)
	check(bot.approach == bot.Approach.STEP,"stamina lock rejects sprint")
	wing.stamina_locked = false
	bot._choose_run(wing,b,0.6)
	check(bot.approach == bot.Approach.STAND,"no new run on late ball")
	b.global_position.z = 0.6
	bot._choose_run(wing,b,1.6)
	check(bot.approach == bot.Approach.STAND,"no new run at the tape")

# Attack selection must survive a new ball ID, but never a deflection,
# wrong target, stranded attacker, new rotation or disabled enhancement.
func check_personal_sets(team) -> void:
	prepare(game.player)
	var good := true
	var front_count := 0
	for rot in 6:
		r.rot[1] = rot
		team.sync(r)
		if team.outside != game.player: continue
		front_count += 1
		var s: Player = team.setter
		var mb: Player = team.middle
		var bot = r.bots[mb]
		var allies: Array = team.players.duplicate()
		allies.erase(mb)
		s.global_position = Vector3(1,0,2)
		mb.global_position = Vector3(-4.8,0,1.7)
		for reason in ["bad_set","middle","deflection","distance","low","toggle","third","rotation"]:
			game.player.global_position = Vector3(-8.5,0,6.5)
			r.touch_count = 1
			r.touch_side = 1
			r.last_toucher = team.bases.find_key(6)
			r.last_touch_kind = 1
			b.strike_seq += 1
			team.sync(r)
			team.second(r,s,s.global_position,0.4,true)
			team.start_set(r,s,7.6,0.0,mb if reason == "middle" else game.player)
			r.touch_count = 2
			r.last_toucher = s
			r.last_touch_kind = 2
			b.strike_seq += 2
			b.global_position = Vector3(1.6,2.6,2.6)
			b.vel = Vector3(3.9 if reason == "bad_set" else -4.1,9.9,-0.47)
			team.sync(r)
			if reason not in ["bad_set","middle"]:
				good = good and team.pin_set == b.strike_seq and bot._pick_receiver(mb,allies,team.pin_point,1.5,2) == game.player
				match reason:
					"deflection": b.strike_seq += 1
					"distance": game.player.global_position = Vector3(7.5,0,13)
					"low":
						game.player.global_position = team.pin_point
						b.global_position = team.pin_point + Vector3.UP * 2.0
						b.vel = Vector3.DOWN * 7.0
					"toggle":
						toggle()
						toggle()
					"third": r.touch_count = 3
					"rotation": r.rot[1] = (rot + 1) % 6
				team.sync(r)
			good = good and team.pin_set == -1 and team._pin_by == null
	check(good and front_count == 3, "human OH keeps only a playable personal set in all front rotations")

func toggle():
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_F7
	ctl._input(event)

func start():
	var cfg = get_node("/root/GameConfig")
	cfg.team_size = 6
	cfg.match_intro = false
	cfg.instant_replays = false
	cfg.replay_capture = false
	cfg.court_half_width = 7.6
	cfg.court_half_length = 13.6
	ctl.player_role = "OH1"
	seed(137)
	game = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(game)
	r = game._rally
	b = r.ball
	for i in 650:
		await get_tree().physics_frame
		if ctl.teams.size() == 2 and game._phase == 4 and r.live and r.serve_done: break
	check(ctl.teams.size() == 2 and game._phase == 4, "isolated live 6v6")
	if failed:
		get_tree().quit()
		return
	game.set_physics_process(false)
	var team = ctl.teams[1]
	var shared := [Player.FEEL.move_speed, Player.FEEL.jump_max_velocity, Player.FEEL.dive_speed, Ball.PHYS.gravity]
	toggle()
	var base := measure(game.player,"F7 off")
	toggle()
	var oh := measure(game.player,"OH1 keyboard")
	var other := measure(team.roles.find_key("OH2"),"OH2 CPU")
	var mb := measure(team.middle,"MB")
	var op := measure(team.opposite,"OP")
	var s := measure(team.setter,"S")
	out("columns = run, launch, apex, perfect frames, dive, receive error X, set error X, spike speed Z, spike X, spike Z")
	var equal := true
	for i in oh.size(): equal = equal and absf(oh[i]-other[i]) < 0.005
	check(equal, "same human and bot OH effects")
	check(s[0] > oh[0] and oh[0] > op[0] and op[0] > mb[0] and absf(op[0]-base[0]) < 0.005, "run speed")
	check(mb[2] > op[2] and op[2] > oh[2] and oh[2] > base[2] and base[2] > s[2], "jump apex")
	check(mb[3] > oh[3] and oh[3] == base[3] and base[3] > 0, "perfect block duration")
	check(oh[4] > s[4] and s[4] > op[4] and op[4] > mb[4] and mb[4] > 1.0, "dive distance")
	check(oh[5] < s[5] and s[5] < op[5] and op[5] < mb[5], "receive control")
	check(s[6] < oh[6] and oh[6] < op[6] and op[6] < mb[6], "set control")
	check(op[7] > oh[7] and oh[7] > mb[7] and mb[7] > s[7] and s[7] > 0, "attack pace")
	check(oh[8] < op[8] and op[8] < mb[8] and mb[8] < s[8], "near-line aim control")
	check(absf(op[9]-base[9]) < 0.01 and absf(s[9]-base[9]) < 0.01, "retain attack depth")
	check(shared == [Player.FEEL.move_speed, Player.FEEL.jump_max_velocity, Player.FEEL.dive_speed, Ball.PHYS.gravity], "shared physics unchanged")
	compare_swings(team)
	prepare(game.player)
	r.serve_done = false
	p.velocity.y = 10.0
	ctl.attributes._jump(false,p)
	check(p.velocity.y == 10.0, "serve launch unchanged")
	r.serve_done = true
	r.serve_received = false
	b.hit_by = p
	b.last_hit_kind = 3
	b.strike_seq += 1
	b.global_position = Vector3(0,4,13)
	p.aim_point = Vector3(7.5,0,-7)
	var serve := Vector3(7,4,-20)
	b.vel = serve
	ctl.attributes._touch(3,p)
	check(b.vel == serve, "serve flight unchanged")
	r.serve_received = true
	r.practice = true
	check(not ctl.attributes._live(), "practice rejected")
	r.practice = false
	r.team_size = 5
	check(not ctl.attributes._live(), "partial format rejected")
	r.team_size = 6
	game._net_role = 1
	check(not ctl.attributes._live(), "network role rejected")
	game._net_role = 0
	check(ctl.attributes._live(), "local format restored")
	ctl._detach()
	ctl.attributes_on = false
	ctl._attach(game)
	check(ctl.active and ctl.attributes.profiles.is_empty() and ctl._brains.size() == 11, "attributes off retains AI")
	var off := measure(game.player,"F6 off")
	compare_swings(ctl.teams[1])
	check_run_choices(ctl.teams[1])
	check_personal_sets(ctl.teams[1])
	for i in base.size(): check(absf(base[i]-off[i]) < 0.005,"no stacking or residual effect %d" % i)
	out("FAIL attribute checks" if failed else "TEST OK attributes")
	get_tree().quit()
