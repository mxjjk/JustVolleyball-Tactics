extends Node
# Borrow only launch positions and velocities, with a fresh CPU decision on the lab court.
enum {FRONT, BACK, SWITCH, OP_NEAR, OP_FAR, LEFT, OP_ASSIST}
const CASES := [
	{"id":"front", "rotation":0,
	 "pos":[[-6.803,0,5.450],[1.016,0,2.390],[3.026,0,1.875],[-2.258,0,8.379],[0.743,0,8.465],[4.965,0,6.155]],
	 "vel":[[0,0,0],[0,0,0],[2.249,0,-1.227],[4.247,0,0],[0.767,0,-0.467],[0.029,0,-0.029]],
	 "ball":Vector3(5.3293,1.2652,5.2525), "launch":Vector3(-2.3971,7.1346,-2.9300)},
	{"id":"back", "rotation":2,
	 "pos":[[1.56,0,5.49],[1.838,0,6.345],[-1.028,0,9.143],[-3.742,0,1.007],[0.73,1.243,0.442],[-3.918,0,9.652]],
	 "vel":[[-3.121,0,0],[-0.095,0,-4.441],[0,0,0],[6.992,0,1.803],[1.781,-5.337,0],[0,0,0]],
	 "ball":Vector3(-4.0386,1.3612,8.9478), "launch":Vector3(2.3913,8.2411,-4.5639)},
	{"id":"switch", "rotation":5,
	 "pos":[[-4.061,0,5.158],[0.971,0,2.37],[-0.314,0,1.564],[0,0,8.84],[2.743,0,8.562],[2.541,0,2.204]],
	 "vel":[[0,0,0],[0,0,0],[0,0,0],[0,0,0],[0,0,0],[0,0,0]],
	 "ball":Vector3(-3.8829,1.0488,4.1803), "launch":Vector3(2.7422,9.5901,-0.7540)},
	{"id":"opnear","rotation":4,
	 "pos":[[-0.0504,0,8.6294],[-5.0342,0,7.6296],[-1.1891,2.1344,0.7135],[1.5027,0.0009,8.583],[0.1312,2.109,0.6001],[-0.5396,0.0009,1.7857]],
	 "vel":[[0,0,0],[-0.3289,0,0],[0,-3.8493,0],[0,0,0],[-1.2474,-3.8822,0.0002],[0,0,0]],
	 "ball":Vector3(-4.8808,1.327,6.7995),"launch":Vector3(2.1757,7.7465,-3.6859)},
	{"id":"opfar","rotation":5,
	 "pos":[[-6.2731,0,7.923],[-1.3391,0,2.6728],[1.1329,3.2773,1.5095],[0,0,8.84],[2.8482,0,8.5001],[2.5648,0,1.5437]],
	 "vel":[[0,0,0],[5.7692,0,3.0156],[0,0.497,0],[0,0,0],[0,0,0],[-7.043,0,-0.3996]],
	 "ball":Vector3(0.0483,0.5041,3.9639),"launch":Vector3(1.9512,6.591,-1.9515)},
	# Synthetic pass that pulls S to the left pin, viewed from the other end.
	{"id":"left", "ball":Vector3(-1.83,1.23,5.3), "launch":Vector3(-1.06,9.55,-1.77)},
	# Give a CPU with a strong preference for dumping a playable high dig.
	{"id":"opassist", "ball":Vector3(-3.9,1.17,6.9), "launch":Vector3(2.84,9.4,-2.64)}
]
var sim
var ctl
var index := 0
var tick := -1
var report: FileAccess
var engaged := false
var nearest_depth := 999.0
var rescue := false
var yielded := false
var widest := 0.0
var retreat := 0.0
var lineup: Array = []
var passer := 5
var test_rotation := 5
var test_seed := 137
var attacking_side := 1
var contact_x := 0.0
var spaced := false
var second := false
var open_left := false
var defend_count := 0
var coverage := false
var late := false
var relief := -1
var relief_kind := -1
var op_claim := false

func _ready():
	if DisplayServer.get_name() != "headless": return
	var args := OS.get_cmdline_user_args()
	rescue = "--case-save" in args
	late = "--case-late" in args
	if "--case-back" in args:
		index = BACK
	elif "--case-switch" in args or late:
		index = SWITCH
		passer = 0
	elif "--case-opnear" in args or "--case-opfar" in args:
		index = OP_NEAR if "--case-opnear" in args else OP_FAR
		passer = 1
	elif "--case-left" in args or "--case-opassist" in args:
		index = LEFT if "--case-left" in args else OP_ASSIST
		attacking_side = -1
	for arg in args:
		if arg.begins_with("--test-seed="): test_seed = int(arg.get_slice("=",1))
		if arg.begins_with("--setter-rot="): test_rotation = int(arg.get_slice("=",1))
	process_physics_priority = -25
	report = FileAccess.open(OS.get_executable_path().get_base_dir()+"/report.txt", FileAccess.WRITE)
	ctl = get_node("/root/JVFixedSetter")
	call_deferred("start")

func out(line):
	report.store_line(str(line))
	report.flush()

func start():
	var g = get_node("/root/GameConfig")
	g.team_size = 6
	g.match_intro = false
	g.instant_replays = false
	g.difficulty = 2
	g.replay_capture = false
	g.court_half_width = 7.6
	g.court_half_length = 13.6
	seed(test_seed)
	sim = load("res://game/main/main.tscn").instantiate()
	get_tree().root.add_child(sim)
	if index >= SWITCH:
		sim._rally.rot[1] = 5 if attacking_side == -1 else CASES[index].rotation
		sim._rally.rot[-1] = test_rotation
	lineup.resize(6)
	for p in sim._rally.players:
		if p.team_side == attacking_side:
			lineup[sim._rally.slots[p]] = p
	seed(test_seed)

func vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

func launch(r):
	var spec = CASES[index]
	var b = r.ball
	var mirror := Vector3(attacking_side,1,attacking_side)
	if attacking_side == -1:
		var team = ctl.teams[attacking_side]
		passer = 3 if team.front(lineup[2]) else 2
		if index == OP_ASSIST:
			passer = 1
			var op = r.bots[team.opposite]
			op.dump_chance = 1.0
			op._second_ball_roll = true
		var human = ctl.teams[1].players[0]
		human.global_position = Vector3(-5.1,0,8.4)
		human.velocity = Vector3.ZERO
	else:
		r.rot[1] = spec.rotation
	for i in 6:
		var p = lineup[i]
		if attacking_side == -1:
			var team = ctl.teams[attacking_side]
			var zone: int = team.zones[p]
			var x := -4.0 if zone in [4,5] else (4.0 if zone in [2,1] else 0.0)
			var z := (3.95 if p == team.outside else 1.85) if team.front(p) else 8.8
			p.global_position = Vector3(x,0,z) * mirror
			if index == OP_ASSIST:
				if p == team.setter: p.global_position = Vector3(-4.2,0,7.3) * mirror
				if p == team.opposite: p.global_position = Vector3(2.9,0,2.15) * mirror
				if not team.front(p) and team.bases[p] == 5:
					p.global_position = Vector3(-3.0,0,8.15) * mirror
			else:
				if i == passer: p.global_position = Vector3(-2.02,0,6.25) * mirror
				if p == team.setter: p.global_position = Vector3(-1.4,0,2.35) * mirror
			p.velocity = Vector3.ZERO
		else:
			p.global_position = vec(spec.pos[i])
			p.velocity = vec(spec.vel[i])
		p.touch_barred_self = i == passer
		if p.is_bot:
			var ai = r.bots[p]
			ai._think_timer = 0.0
			ai._react_delay = 0.0
			ai._awaiting_serve = false
			ai._serving = false
	if rescue:
		# Same near-net ball with S stranded too far away to reach it.
		lineup[1].global_position = Vector3(-6.3, 0.0, 11.5)
	if late:
		# OH2 far from the left lane on a short, low first ball. Do not force a set to 4.
		lineup[5].global_position = Vector3(6.7,0,10.7)
	# This fixture starts after a dig. Clear the preceding live serve's
	# attack restriction and crossing history before replaying the pass.
	seed(test_seed)
	r.serve_received = true
	r.serve_crossed = true
	r.serve_attack_window = false
	r.prev_ball_side = attacking_side
	r.serve_side = -attacking_side
	r.touch_count = 1
	r.touch_side = attacking_side
	r.last_touch_side = attacking_side
	r.last_touch_kind = 1
	r.last_toucher = lineup[passer]
	r.touch_lock = 0.0
	b.hit_by = lineup[passer]
	b.strike_source = lineup[passer]
	b.last_hit_kind = 1
	b._pending_hitstop = 0.0
	r.team_last_toucher[attacking_side] = lineup[passer]
	b.global_position = spec.ball * mirror
	b.vel = spec.launch * mirror
	if late:
		b.global_position = Vector3(1.25,1.4,2.2)
		b.vel = Vector3(0,5.4,0)
	b.strike_seq += 1
	b.dive_g = 1.0
	b.float_serve = false
	b.curve = 0
	b.frozen = false
	b.hitstop_left = 0
	b.spike_lock = 0
	ctl._physics_process(0.016)
	out(["start",spec.id, r.court_slot(lineup[1])])
	tick = 0

func _physics_process(_dt):
	if not is_instance_valid(sim) or index >= CASES.size(): return
	var r = sim._rally
	if tick < 0:
		if r.live and r.serve_done and sim._phase == 4 and not ctl._brains.is_empty():
			if attacking_side == -1 and (not r.serve_crossed or r.ball.global_position.z > -0.65): return
			launch(r)
		return
	tick += 1
	var ai = r.bots[lineup[1]]
	engaged = engaged or ai.plan.setter_has_ball(r)
	if index == LEFT:
		check_left(r, ai.plan)
		return
	if index in [OP_NEAR, OP_FAR, OP_ASSIST]:
		check_relief(r, ai.plan)
		return
	if index == SWITCH:
		check_switch(r)
		return
	var depth: float = absf(lineup[1].global_position.z)
	nearest_depth = minf(nearest_depth, depth)
	retreat = maxf(retreat, depth - nearest_depth)
	if r.bots[lineup[2]]._yielding:
		yielded = true
		widest = maxf(widest, lineup[2].global_position.x)
	if not r.live or r.touch_count != 1 or r.last_toucher != lineup[passer] or tick > 120:
		var which: String = "save" if rescue else CASES[index].id
		var ok: bool = engaged and r.touch_count == 2 and r.last_toucher == lineup[1]
		if rescue:
			ok = not engaged and not yielded and r.touch_count == 2 and r.last_toucher != lineup[1]
		elif index == FRONT:
			ok = ok and yielded and widest >= 3.45
		else:
			ok = ok and nearest_depth < 3.6 and retreat < 1.0
		out(["case",which,"S",engaged,"touch",r.touch_count,"by",r.slots.get(r.last_toucher,-1),"ticks",tick,"depth",nearest_depth,"backtrack",retreat,"yield",yielded,"wide",widest,"ball",r.ball.global_position])
		if ok: out("TEST OK " + which)
		else: out("FAIL " + which + " movement or second touch")
		index = CASES.size()
		get_tree().quit()


# Count actual court positions, not just assignments or requested destinations.
func check_switch(r):
	var home = ctl.teams[1]
	var opp = ctl.teams[-1]
	var wing = lineup[5]
	if r.touch_count == 1 and r.bots[wing]._shape == 1 and wing.global_position.x < -2.5:
		open_left = true
	if r.touch_count == 2 and r.touch_side == 1:
		second = r.last_toucher == lineup[1]
		coverage = coverage or r.bots[lineup[3]]._shape == 3
		var in_place := 0
		for q in opp.players:
			if opp.front(q) or r.bots[q]._shape != 2: continue
			var x: float = q.global_position.x * opp.side
			var z: float = q.global_position.z * opp.side
			match opp.bases[q]:
				5: if x < -2.5 and z > 5.5: in_place += 1
				6: if absf(x) < 2.0 and z > 9.1: in_place += 1
				1: if x > 2.5 and z > 5.5: in_place += 1
		defend_count = maxi(in_place, defend_count)
	if r.live and r.touch_count in [1,2] and r.touch_side == 1 and tick < 265: return
	var which := "late" if late else "switch"
	var ok: bool = engaged and second and home.zones[home.setter] == 4 and home.zones[wing] == 2 \
		and home.outside == wing and not r.bots.has(lineup[0]) and r.touch_count == 3 and r.touch_side == 1
	if late:
		ok = ok and not open_left and r.last_toucher == lineup[2]
	else:
		ok = ok and open_left and coverage and defend_count == 3 and r.last_toucher == wing and r.last_touch_kind == 3 \
			and r.ball.global_position.x < -3.2 and wing.global_position.x < -3.2
	out(["case",which,"S",second,"opened",open_left,"cover",coverage,"defenders",defend_count,
		"rotation",test_rotation,"third",r.slots.get(r.last_toucher,-1),"ball",r.ball.global_position,"ticks",tick])
	if ok: out("TEST OK " + which)
	else: out("FAIL " + which + " switch, cover or third touch")
	index = CASES.size()
	get_tree().quit()

func check_relief(r, plan):
	if r.touch_count == 1:
		op_claim = op_claim or plan.owner == plan.opposite
		if r.live and r.touch_side == attacking_side and tick < 155: return
	if r.touch_count == 2 and r.touch_side == attacking_side:
		# The rally clears last_toucher when a second ball crosses the net.
		# Preserve the actual second contact for failure reports.
		if r.last_toucher != null:
			relief = r.slots.get(r.last_toucher, -1)
			relief_kind = r.last_touch_kind
		if index != OP_FAR and r.live and tick < 260: return
	var which: String = CASES[index].id
	var ok: bool = not engaged and plan.opposite == lineup[4] and not r.bots.has(ctl.teams[1].players[0])
	if index != OP_FAR:
		ok = ok and op_claim and relief == 4 and relief_kind == 2 and r.touch_count == 3 \
			and r.touch_side == attacking_side and r.last_toucher != plan.opposite and r.last_touch_kind == 3
		if index == OP_NEAR:
			ok = ok and r.last_toucher == lineup[5] and r.ball.global_position.x < -3.2
	else:
		ok = ok and not op_claim and relief in [2,3,5]
	out(["case",which,"OP requested",op_claim,"second",relief,"kind",relief_kind,
		"by",r.slots.get(r.last_toucher,-1),"ball",r.ball.global_position,"ticks",tick])
	if ok: out("TEST OK " + which)
	else: out("FAIL " + which + " relief set")
	index = CASES.size()
	get_tree().quit()

func check_left(r, team):
	var defense = ctl.teams[1]
	var mb = defense.players[3]
	if r.touch_count == 2 and r.touch_side == attacking_side:
		if not second:
			second = r.last_toucher == team.setter
			contact_x = r.ball.global_position.x * attacking_side
		spaced = spaced or (absf(mb.global_position.x) < 1.8 and mb.global_position.z > 9.1)
	if r.live and r.touch_side == attacking_side and r.touch_count in [1,2] and tick < 270: return
	var expected = team.opposite if team.front(team.opposite) else team.middle
	var end_x: float = r.ball.global_position.x * attacking_side
	var ok: bool = engaged and second and contact_x < -2.6 and spaced and r.touch_count == 3 \
		and r.touch_side == attacking_side and r.last_toucher == expected and r.last_touch_kind == 3 \
		and end_x > contact_x + 1.9 and (end_x > 3.0 if expected == team.opposite else end_x > -1.4)
	out(["case","left","rotation",test_rotation,"S",second,"from",contact_x,"third",r.slots.get(r.last_toucher,-1),
		"to",end_x,"expected",team.roles[expected],"MB covers 6",spaced])
	if ok: out("TEST OK left")
	else: out("FAIL left set or defense")
	index = CASES.size()
	get_tree().quit()
