extends Node
# Local-only headless integration test. The PowerShell launcher isolates all profile writes.
var report: FileAccess
var sim
var ctl
var steps := 0
var failed := false
var known: Array
var start_z := 0.0
var closest := 99.0
var last_touch
var seconds := 0
var backs := 0
var substitutions := 0
var priority_checked := false
var last_rot := -1
var marker_seen := false
var requested := false
var via_menu := false
var default_verified := false
var formation_seen := false
var assigned_cover := false
var approach_before_pass := false
var hits_s := 0
var retreats := 0
var handoffs := 0
var peaks := {}
var prev_flights := {}
var clears := 0
var min_separation := 99.0
var active_plans := {}
var target_rot := 3
var test_seed := 137
var fed_receive := false
var leaving_ends := 0
var switches := 0
var initial_roles := {}

func out(value):
	report.store_line(str(value))
	report.flush()

func check(ok: bool, label: String):
	if not ok:
		failed = true
		out("FAIL " + label)
	else:
		out("PASS " + label)

func _ready():
	report = FileAccess.open(OS.get_executable_path().get_base_dir() + "/report.txt", FileAccess.WRITE)
	requested = "--jv-fixed-setter" in OS.get_cmdline_user_args()
	via_menu = "--test-menu" in OS.get_cmdline_user_args()
	for item in OS.get_cmdline_user_args():
		if item.begins_with("--test-seed="): test_seed = int(item.get_slice("=",1))
		if item.begins_with("--setter-rot="): target_rot = int(item.get_slice("=",1))
	ctl = get_node_or_null("/root/JVFixedSetter")
	call_deferred("start")

func key(code):
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.pressed = down
		get_viewport().push_input(e, true)

func hover(btn):
	var pos = btn.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	get_viewport().push_input(motion, true)
	return get_viewport().gui_get_hovered_control()

func click(btn):
	var pos = btn.get_global_rect().get_center()
	hover(btn)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = pos
		e.global_position = pos
		e.pressed = down
		e.button_index = MOUSE_BUTTON_LEFT
		get_viewport().push_input(e, true)

func page_label(page: Control, caption: String) -> Label:
	for item in page.find_children("*", "Label", true, false):
		if item.text == caption: return item
	return null

func lobby_entry_ok(m, ui) -> bool:
	var title: Label = m._local_panel._title
	var header: Rect2 = title.get_parent().get_global_rect()
	var rect: Rect2 = ui.entry.get_global_rect()
	return ui.entry.get_parent() == title.get_parent() and header.encloses(rect) \
		and title.get_global_rect().end.x < rect.position.x and absf(header.end.x - rect.end.x) < 1.1 \
		and ui.entry.is_visible_in_tree() and hover(ui.entry) == ui.entry

func check_away(m, ui, page: Control, name: String):
	key(KEY_F6)
	check(m._visible_page() == page and not ui.entry.is_visible_in_tree() and not ui.is_processing_input() \
		and (ui.overlay == null or not ui.overlay.visible), "no entry or F6 on " + name)

func exercise_menu():
	var m = load("res://game/ui/menu.tscn").instantiate()
	get_tree().root.add_child(m)
	for i in 20: await get_tree().process_frame
	var ui = ctl.selector
	check(not ctl.active and is_instance_valid(ui.entry) and m._local.is_ancestor_of(ui.entry) \
		and m._home.find_child("FixedSetterRow", true, false) == null, "entry belongs only to the local match")
	var local = page_label(m._home,"local")
	check_away(m,ui,m._home,"home")
	check(ui.entry.get_theme_font("font").has_char(0x4e8c), "Chinese glyph")
	# A brand new lab profile shows the game's tutorial invitation once.
	# Dismiss only that welcome backdrop, then verify a real button click.
	var top = hover(local)
	if top is ColorRect and m.is_ancestor_of(top):
		var titles = top.get_parent().find_children("*","Label",true,false)
		if titles.any(func(l): return l.text == "welcome to just volleyball!"):
			click(local)
			for i in 5: await get_tree().process_frame
			out("Dismissed the game's welcome screen in the isolated profile")
	click(local)
	for i in 25: await get_tree().process_frame
	check_away(m,ui,m._local_choose,"local and LAN chooser")
	var standard = page_label(m._local_choose,"standard")
	click(standard)
	for i in 25: await get_tree().process_frame
	check(m._visible_page() == m._local and lobby_entry_ok(m,ui), "local header entry receives pointer events")
	check(ui.entry.text.contains("原版 AI"), "local match starts with stock AI")
	out(["lobby",m._local_size,ui.entry.text,ui.entry.get_global_rect()])
	var lobby_size: int = m._local_size
	var mode = m.process_mode
	click(ui.entry)
	for i in 3: await get_tree().process_frame
	check(ui.overlay != null and ui.overlay.visible, "click opens menu")
	var descriptions = ui.overlay.find_children("*","Label",true,false)
	check(descriptions.any(func(l):return l.text.begins_with("发球后") and ui.overlay.get_global_rect().encloses(l.get_global_rect())), "rotation key shown inside the menu")
	check(ui.overlay.get_global_rect().encloses(ui.fixed.get_global_rect()) and ui.overlay.get_global_rect().encloses(ui.scope.get_global_rect()), "buttons in view")
	check(ui.confirm.text == "确定" and ui.overlay.get_global_rect().encloses(ui.confirm.get_global_rect()) and hover(ui.confirm) == ui.confirm, "separate confirmation button in view")
	check(not ui._fixed and hover(ui.fixed) == ui.fixed and hover(ui.stock) == ui.stock, "both modes visible with stock selected")
	click(ui.fixed)
	click(ui.scope)
	check(ui._fixed and not ctl.active and ui.overlay.visible and not ctl.setters_only, "mode and markers wait for confirmation")
	var panel: Rect2 = ui.overlay.get_global_rect()
	check(ui._levels == [0,0] and ctl.home_level == 0 and ctl.away_level == 0, "both teams follow game difficulty by default")
	check(ctl.preview_on and ctl.skip_intro, "preview and skip intro default on in fixed mode")
	check(ctl.attributes_on and ui._attributes and ui.stats_label.text.contains("100"), "attributes on by default, baseline shown")
	check(ctl.back_attacks and ui._back, "back attacks enabled by default")
	for btn in [ui.preview_button,ui.intro_button,ui.attributes_button,ui.back_button]:
		check(panel.encloses(btn.get_global_rect()) and hover(btn) == btn, "option in view and clickable")
		click(btn)
	check(not ui._preview and not ui._skip_intro and ctl.preview_on and ctl.skip_intro, "options pending until confirmed")
	check(not ui._attributes and ctl.attributes_on and ui.stats_label.text.contains("基础能力"), "attributes pending")
	check(not ui._back and ctl.back_attacks, "back attacks pending")
	for team in 2:
		for n in [1,2,3,0]:
			var option: Button = ui.level_buttons[team][n]
			check(panel.encloses(option.get_global_rect()) and hover(option) == option, "level button reachable %d %d" % [team,n])
			click(option)
			check(ui._levels[team] == n and ui._levels[1-team] == 0, "independent difficulty row")
	click(ui.level_buttons[0][2])
	click(ui.level_buttons[1][3])
	key(KEY_ESCAPE)
	key(KEY_F6)
	check(ui._levels == [0,0], "Esc cancels both levels")
	check(not ui._fixed and not ui._setters_only and not ctl.active, "Esc cancels mode and marker edits")
	check(ui._preview and ui._skip_intro, "Esc cancels both options")
	check(ui._attributes, "Esc cancels attributes")
	check(ui._back, "Esc cancels pending back attacks")
	click(ui.back_button)
	click(ui.attributes_button)
	click(ui.preview_button)
	click(ui.level_buttons[0][1])
	click(ui.level_buttons[1][3])
	click(ui.fixed)
	check(ui.overlay.visible and not ctl.active and ctl.home_level == 0, "fixed button does not save difficulty")
	click(ui.confirm)
	key(KEY_F6)
	check(ctl.home_level == 1 and ctl.away_level == 3 and ui._levels == [1,3], "confirm and reopen levels")
	check(not ctl.preview_on and ctl.skip_intro and not ui._preview, "preview toggles independently")
	check(not ctl.attributes_on and not ui._attributes, "attribute toggle persists")
	check(not ctl.back_attacks and not ui._back, "back attack toggle persists")
	click(ui.back_button)
	click(ui.attributes_button)
	click(ui.intro_button)
	click(ui.level_buttons[1][0])
	click(ui.stock)
	check(ctl.active and ui.overlay.visible and not ui._fixed, "stock button only selects mode")
	click(ui.confirm)
	key(KEY_F6)
	check(not ctl.active and ui._levels == [1,0], "save difficulty without enabling fixed mode")
	check(not ui._skip_intro and not ui._preview and ui._attributes and ui._back, "stock mode remembers confirmed options")
	click(ui.intro_button)
	click(ui.preview_button)
	click(ui.level_buttons[0][0])
	click(ui.level_buttons[1][0])
	click(ui.fixed)
	click(ui.confirm)
	key(KEY_F6)
	check(ui._levels == [0,0], "back to game difficulty")
	check(ctl.attributes_on and ui._attributes, "attributes restored")
	check(ctl.back_attacks and ui._back, "back attacks restored")
	check(ui.role_buttons.size() == 5 and ctl.player_role == "", "all role buttons and automatic default")
	out(["panel",panel,ui.fixed.get_global_rect(),ui.role_tip.get_global_rect()])
	for id in ["OH1","MB1","OP","S",""]:
		var btn = ui.role_buttons[id]
		var previous: String = ctl.player_role
		check(panel.encloses(btn.get_global_rect()) and hover(btn) == btn, "role target visible " + id)
		click(btn)
		for frame in 3: await get_tree().process_frame
		check(ui._pending == id and ctl.player_role == previous and ui.overlay.visible, "preview " + id)
		if id:
			var row: Array = ctl.attributes.profile(id)
			if id == "OH1": check(ui.role_tip.text.contains("后三") and ui.role_tip.text.contains("中路"), "OH centre lane in panel")
			if id == "OP": check(ui.role_tip.text.contains("后二"), "OP lane in panel")
			check(row.size() == 8 and ui.stats_label.text.contains("移速 %d" % row[0]) and ui.stats_label.text.contains("鱼跃 %d" % row[7]), "attribute values " + id)
		check(panel.encloses(ui.role_tip.get_global_rect()) and panel.encloses(ui.scope.get_global_rect()) and descriptions.all(func(l):return panel.encloses(l.get_global_rect())), "role labels in view " + id)
		key(KEY_ESCAPE)
		key(KEY_F6)
		for frame in 2: await get_tree().process_frame
		check(ui._pending == previous and ctl.player_role == previous, "cancel preview " + id)
		click(btn)
		click(ui.confirm)
		for frame in 2: await get_tree().process_frame
		check(ctl.active and ctl.player_role == id and not ui.overlay.visible and m.process_mode == mode, "confirm " + id)
		check(lobby_entry_ok(m,ui) and m._local_size == lobby_size, "right-aligned button leaves title and team size intact " + id)
		key(KEY_F6)
		for frame in 2: await get_tree().process_frame
		check(ui._pending == id, "remember role in session " + id)
	click(ui.stock)
	click(ui.scope)
	click(ui.confirm)
	key(KEY_F6)
	await get_tree().process_frame
	check(ctl.setters_only and ui.overlay.visible, "mouse selects setters only")
	click(ui.scope)
	check(not ui._setters_only and not ctl.active, "mouse selects all roles without opting in")
	click(ui.fixed)
	click(ui.confirm)
	check(not ctl.setters_only, "confirm marker scope")
	check(ctl.active and not ui.overlay.visible and m.process_mode == mode, "mouse selects setter")
	key(KEY_F6)
	check(ui.overlay.visible, "F6 opens menu")
	key(KEY_ESCAPE)
	check(ctl.active and not ui.overlay.visible and m.process_mode == mode, "escape cancels")
	key(KEY_F6)
	await get_tree().process_frame
	click(ui.stock)
	click(ui.confirm)
	check(not ctl.active and not ctl.is_physics_processing(), "select stock")
	key(KEY_F6)
	await get_tree().process_frame
	click(ui.fixed)
	click(ui.confirm)
	for i in 3: await get_tree().process_frame
	check(ctl.active and not ui.overlay.visible, "reselect the fixed mode")
	# Use the actual size stepper. Neither opening settings nor changing the
	# number of players should remove, duplicate or move the header control.
	var label = page_label(m._local, "%dv%d" % [lobby_size,lobby_size])
	check(label != null, "team-size selector available")
	if label:
		check((lobby_size == 6) != ui.entry.text.contains("仅 6v6"), "team-size hint follows the lobby")
		var plus = label.get_parent().get_children().back()
		for i in 6:
			if m._local_size == 6: break
			click(plus)
			for frame in 5: await get_tree().process_frame
		check(m._local_size == 6 and lobby_entry_ok(m,ui) and not ui.entry.text.contains("仅 6v6"), "6v6 lobby ready")
		out(["lobby",m._local_size,ui.entry.text,ui.entry.get_global_rect()])
	var back = m._local.find_children("*","Button",true,false).filter(func(b):return b.text=="back" and b.is_visible_in_tree())[0]
	check(hover(back) == back, "original Back button receives clicks")
	click(back)
	for i in 30: await get_tree().process_frame
	check_away(m,ui,m._home,"return to home")
	click(local)
	for i in 25: await get_tree().process_frame
	check_away(m,ui,m._local_choose,"return to local chooser")
	click(standard)
	for i in 25: await get_tree().process_frame
	check(lobby_entry_ok(m,ui) and m.find_children("SetterMode","Button",true,false).size() == 1 and ctl.active, "one entry on re-opening")
	key(KEY_F6)
	check(ui.overlay.visible, "reopened lobby accepts F6")
	key(KEY_ESCAPE)
	m.queue_free()
	for i in 3: await get_tree().process_frame
	check(ctl.active and ui.entry == null and not ui.is_processing_input(), "menu cleanup")

func start():
	# Load the match resources synchronously before exercising the menu, which
	# can also warm them up in a background thread on the dummy renderer.
	var game_scene = load("res://game/main/main.tscn")
	if via_menu:
		await exercise_menu()
		requested = true
	seed(test_seed)
	var m = game_scene.instantiate()
	var g = get_node("/root/GameConfig")
	g.team_size = 6
	g.match_intro = false
	g.instant_replays = false
	g.difficulty = 2
	g.replay_capture = false
	g.court_half_width = 7.6
	if g.get("court_half_length") != null: g.court_half_length = 13.6
	get_tree().root.add_child(m)
	sim = m
	if not requested:
		return
	if not is_instance_valid(ctl) or ctl.is_queued_for_deletion():
		check(false, "opt-in controller missing")
		get_tree().quit()
		return
	seed(test_seed)
	# Start the CPU-only side with S in back centre unless exercising another rotation.
	m._rally.rot[-1] = target_rot
	check(ctl._eligible(m) and m._bots.size() == 11, "local match, 11 bots")
	out("ready")

func hotkey(shift: bool):
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = KEY_F7
	e.shift_pressed = shift
	ctl._input(e)

func formation_order(team) -> bool:
	for width in [6.0, 7.6, 9.0]:
		var spots := {}
		for member in team.players:
			var v: Vector3 = team.formation(member, width, 13.6, 2.0)
			var x: float = (v.x - 2.0) * team.side
			var z: float = v.z * team.side
			if absf(x) >= width or z < 0.5 or z > 13.6: return false
			spots[team.zones[member]] = Vector2(x, z)
		for row in [[4, 3, 2], [5, 6, 1]]:
			if spots[row[0]].x >= spots[row[1]].x or spots[row[1]].x >= spots[row[2]].x: return false
		for pair in [[4,5], [3,6], [2,1]]:
			if spots[pair[0]].y + 1.0 >= spots[pair[1]].y: return false
	return true

func role_positions(team) -> bool:
	# Use an offset centre and both perspectives to catch sign / slot mistakes.
	for w in [6.0, 7.6, 9.0]:
		var taken := {}
		for p in team.players:
			var role: String = team.roles[p]
			var front: bool = team.front(p)
			var dest := 2 if front else 1
			if role.begins_with("OH"): dest = 4 if front else 6
			elif role.begins_with("MB"): dest = 3 if front else 5
			if team.bases[p] != dest or taken.has(dest): return false
			if dest == 4 and team.outside != p: return false
			taken[dest] = p
			var v: Vector3 = team.defense(p, w, 13.6, 2.0, 0.0)
			var x: float = (v.x - 2.0) * team.side
			var z: float = v.z * team.side
			if dest in [4,5] and x >= -w * 0.5: return false
			if dest in [2,1] and x <= w * 0.5: return false
			if dest in [3,6] and absf(x) > 0.01: return false
			if front and (z > 4.4 or z < 0.85): return false
			if dest == 6 and z < 9.7: return false
			if dest in [1,5]:
				var line := 1.0 if dest == 1 else -1.0
				var straight: Vector3 = team.defense(p,w,13.6,2.0,line)
				var angle: Vector3 = team.defense(p,w,13.6,2.0,-line)
				if z < 7.0 or z > 9.3 or straight.z * team.side < z or angle.z * team.side >= z: return false
				if (straight.x - v.x) * team.side * line <= w * 0.1: return false
				if team.cover_attack(p,w,13.6,2.0,line).z * team.side >= angle.z * team.side: return false
			if front and p != team.setter:
				var tx: float = (team._attack_x(p,w,2.0) - 2.0) * team.side
				if dest == 4 and tx >= -w * 0.55: return false
				if dest == 2 and tx <= w * 0.55: return false
				if dest == 3 and absf(tx) > w * 0.15: return false
		if taken.size() != 6: return false
	return true

func verify_team_calls(r):
	var group = ctl._team_script.new()
	group.setup(r, -1)
	var s = group.setter
	var outside = group.players[0]
	var state = {"serve_side":1, "serve_received":false, "ball":r.ball}
	var ai = r.bots[s]
	var point = outside.global_position
	check(group.reception(state, s, point, 1.4, ai) == outside, "OH can cover an otherwise reachable serve")
	check(group.reception(state, group.players[2], point, 1.4, ai) == outside, "consistent reception call for CPU peers")
	group.clear()
	check(group.reception(state, s, s.global_position, 0.12, ai) == s, "do not leave a direct serve")
	group.clear()
	state.serve_received = true
	check(group.reception(state, s, point, 1.4, ai) == s, "do not reshuffle ordinary defense")
	var first_slot: int = r.slots[sim._all_players[0]]
	var home_s = ctl.teams[1].setter
	var human = sim._all_players[0]
	r.slots[human] = 1
	r.slots[home_s] = first_slot
	var shifted = ctl._team_script.new()
	var ok: bool = shifted.setup(r, 1)
	r.slots[human] = first_slot
	r.slots[home_s] = 1
	check(ok and shifted.roles[human] != "S" and shifted.setter == ctl.teams[1].players[2], "human in initial middle keeps control, S moves to CPU")
	check(role_positions(shifted), "complete six-zone coverage when S shifts away from the human")
	state.serve_side = -1
	state.serve_received = false
	check(shifted.reception(state, human, point, 1.4, ai) == human, "no human reassignment on serve")
	var spot = Vector3(1.29,0,2.15)
	var mirror = shifted.approach(spot,spot,7.6,0.0) + group.approach(-spot,-spot,7.6,0.0)
	check(mirror.length() < 0.001, "short-receive offset mirrors across net")

	var op = group.opposite
	var here: Vector3 = op.global_position
	check(group.roles[op] == "OP" and op != s and group.front(op) != group.front(s), "opposite is across the rotation from S")
	check(ai._op_can_set(here, 0.05), "opposite can play a ball already in reach")
	check(not ai._op_can_set(here + Vector3.RIGHT * 4.0, 1.9), "no long chase on setter dig")
	check(not ai._op_can_set(here + Vector3.RIGHT * 2.0, 0.15), "no unsafe late switch to OP")
	var dig = {"live":true, "serve_done":true, "touch_side":-1, "touch_count":1, "ball":r.ball, "last_toucher":s}
	var other = group.players[2]
	check(group.second(dig,other,here,1.2,false,true) == op and group.organizer(dig) == op, "OP organizes if S took first and OP is close")
	check(group.second(dig,other,here,0.45,false,false) == other, "return to a closer player when OP loses reach")
	check(group.second(dig,other,here,0.32,false,true) != op, "no late reversal to OP")
	group.clear()
	dig.last_toucher = outside
	check(group.second(dig,other,here,1.2,true,true) == s, "OP does not steal the second ball after an ordinary pass")
	group.clear()
	var local_plan = ctl._team_script.new()
	local_plan.setup(r,1)
	dig.touch_side = 1
	dig.last_toucher = local_plan.setter
	check(local_plan.second(dig,human,spot,1.2,false,true) == human, "no OP override on a human call")
	check(local_plan.set_target(human,spot,1.1,7.6,0.0) == spot, "preserve the original target for a human hitter")

# Deliberately crowd two CPU attackers on the same side of S during warmup.
# The regular ball and the AI plans are untouched.
func verify_spacing(r):
	var saved_rot = r.rot[-1]
	r.rot[-1] = 3
	var team = ctl._team_script.new()
	team.setup(r, -1)
	r.rot[-1] = saved_rot
	var left = team.players[3]
	var right = team.players[5]
	var old = [left.global_position, right.global_position]
	left.global_position = Vector3(-0.72,0,-1.7)
	right.global_position = Vector3(-1.14,0,-2.65)
	team._approach = Vector3(0,0,-7)
	team._meeting = Vector3(0,0,-2)
	team._eta = 1.2
	var a: Vector3 = team.clear_lane(left, team._meeting, 7.6,13.6,0)
	var b: Vector3 = team.clear_lane(right, team._meeting, 7.6,13.6,0)
	check(a.x < -1.7 and b.x < -1.7 and a.z < 0.0 and b.z < 0.0, "leave the approach lane without crossing it")
	check(team.gap(a, b) > 1.3, "two attackers use different outlets")
	check(team.gap(a, left.global_position) < 2.66 and team.gap(b, right.global_position) < 2.66, "short sidesteps")
	check(team.clear_lane(left, Vector3.ZERO, 7.6,13.6,0) == a, "hold the opening until the second touch")
	team.clear()
	check(team.outlets.is_empty(), "release lanes on new ball")
	left.global_position = old[0]
	right.global_position = old[1]

func verify_back_spacing(r):
	var saved_rot = r.rot[1]
	r.rot[1] = 5
	var team = ctl._team_script.new()
	team.setup(r,1)
	r.rot[1] = saved_rot
	var human = team.players[0]
	var old = human.global_position
	var left = team.players[3]
	var right = team.players[4]
	var left_spot: Vector3 = team.defense(left,7.6,13.6,0,0)
	var right_spot: Vector3 = team.defense(right,7.6,13.6,0,0)
	human.global_position = Vector3(-5.1,0,8.4)
	var fill: Vector3 = team.back_spacing(left,left_spot,7.6,13.6,0,0,false)
	check(absf(fill.x) < 1.3 and fill.z > 9.4, "cover 6 while a human OH stays at 5")
	check(team.back_spacing(right,right_spot,7.6,13.6,0,0,false) == right_spot, "keep OP at 1 when the left lane is occupied")
	human.global_position = Vector3(0,0,10.4)
	check(team.back_spacing(left,left_spot,7.6,13.6,0,0,false) == left_spot, "resume 5 when human returns to 6")
	human.global_position = Vector3(4.8,0,8.5)
	check(absf(team.back_spacing(right,right_spot,7.6,13.6,0,0,false).x) < 1.3, "cover 6 if a human defends 1")
	human.global_position = Vector3(-4.6,0,3.1)
	check(team.back_spacing(left,left_spot,7.6,13.6,0,0,false) == left_spot, "do not abandon 5 when the human runs to the net")
	human.global_position = old

func verify():
	var r = sim._rally
	check(ctl.setters.size() == 2, "two setters")
	if ctl.setters.size() != 2: return
	known = ctl.setters.duplicate()
	for group in ctl.teams.values(): initial_roles.merge(group.roles)
	check(r.slots[known[0]] == 1 and r.slots[known[1]] == 1, "initial slot identity")
	check(not sim._bots.has(sim._all_players[0]), "human unmodified")
	verify_team_calls(r)
	verify_spacing(r)
	verify_back_spacing(r)
	var expected := ["OH1", "S", "MB1", "MB2", "OP", "OH2"]
	check(ctl._markers.size() == 12 and ctl._subjects.size() == 12, "all role markers created")
	var valid := true
	var displayed := true
	var order_ok := true
	var bases_ok := true
	for i in ctl._subjects.size():
		var member = ctl._subjects[i]
		displayed = displayed and ctl._markers[i].text == expected[r.slots[member]]
	check(displayed, "every marker belongs to its original player")
	var initial = r.rot.duplicate()
	for side in [1, -1]:
		var team = ctl.teams[side]
		var zones := {}
		for rot in 6:
			r.rot[side] = rot
			ctl._physics_process(0.016)
			var front_roles := {}
			for p in team.players:
				valid = valid and team.roles[p] == expected[r.slots[p]]
				valid = valid and team.zones[p] == [4,3,2,5,6,1][r.court_slot(p)]
				if p.is_bot: valid = valid and r.bots[p].plan == team
				if team.front(p): front_roles[team.roles[p].left(2)] = true
			order_ok = order_ok and formation_order(team)
			bases_ok = bases_ok and role_positions(team)
			valid = valid and front_roles.size() == 3 and front_roles.has("OH") and front_roles.has("MB")
			zones[team.zones[team.setter]] = true
		check(zones.size() == 6, "all six zones side %d" % side)
		r.rot[side] = initial[side]
		ctl._physics_process(0.016)
	check(order_ok, "both sides, six receive rotations, width and depth order")
	check(bases_ok, "front-row hitting lanes, back-row coverage and reads in both directions across all rotations")
	check(valid, "role pairs opposite, stable through both rotations, one plan per team")
	var slots := {}
	var stable := true
	for rot in 6:
		r.rot[-1] = rot
		ctl._physics_process(0.016)
		slots[r.court_slot(known[1])] = true
		if ctl.setters != known: stable = false
	r.rot[-1] = target_rot
	check(slots.size() == 6 and stable, "same setter through all rotation indices")
	for role in [1, 2]:
		sim._net_role = role
		check(not ctl._eligible(sim), "exclude network role %d" % role)
	sim._net_role = 0
	r.team_size = 5
	check(not ctl._eligible(sim), "exclude smaller team")
	r.team_size = 6
	r.practice = true
	check(not ctl._eligible(sim), "exclude practice")
	r.practice = false
	hotkey(false)
	check(not ctl.active and sim._bots.values().all(func(bot): return not bot.enabled), "F7 off")
	hotkey(false)
	check(ctl.active and sim._bots.values().all(func(bot): return bot.enabled), "F7 on")
	hotkey(true)
	check(not ctl.markers_on and ctl.active, "Shift+F7 hides markers alone")
	hotkey(true)
	ctl._process(0.01)
	check(ctl.markers_on, "restore all markers")
	var originals = ctl._originals.duplicate()
	ctl._detach()
	check(sim._bots == originals and r.bots == originals, "restore original brains")
	ctl._attach(sim)
	check(ctl.setters == known, "reattach after restore")

func check_choices(r, p):
	var brain = r.bots[p]
	var mate = sim._team_players(p.team_side).filter(func(q): return q != p and q.is_bot)[0]
	var old = r.last_toucher
	var human = sim._all_players[0]
	var near = p.global_position
	var plan = brain.plan
	# Do not alter the live flight's receiver, outlet points or trajectory state.
	var live_plan = plan
	plan = ctl._team_script.new()
	check(plan.setup(r, p.team_side), "create isolated decision test")
	for q in plan.players:
		if q.is_bot: r.bots[q].plan = plan
	check(brain._second_ball(p, mate, near, 1.0) == p, "prefer reachable setter")
	check(plan.setter_has_ball(r), "setter agrees with teammates on the same flight")
	var agreed := true
	for q in plan.players:
		if q.is_bot and r.bots[q]._second_ball(q, mate, near, 1.0) != p: agreed = false
	check(agreed, "all CPU brains select the same reachable setter")
	check(brain._second_ball(p, human, near, 1.0) == human, "never override a human choice")
	check(brain._second_ball(p, mate, near, 1.0) == p, "may return to S after human yields")
	plan.clear()
	check(brain._second_ball(p, mate, near + Vector3.RIGHT * 5, 0.1) == mate, "late ball fallback")
	check(not plan.setter_has_ball(r), "late decision clears setter claim")
	check(brain._second_ball(p, mate, near, 1.0) == mate, "no late ping-pong between players")
	r.last_toucher = p
	var op_available: bool = r.serve_received and brain._op_can_set(near, 1.0)
	var relief = brain._second_ball(p, mate, near, 1.0)
	check(relief != p and relief == (plan.opposite if op_available else mate), "setter dig goes to reachable OP or the native fallback")
	r.last_toucher = old
	for q in live_plan.players:
		if q.is_bot: r.bots[q].plan = live_plan
	check(not live_plan.covers(null, near, 1.0), "no approach without a receiver")
	check(not live_plan.covers(p, near + Vector3.RIGHT * 5, 0.1), "no assumed cover on late pass")
	var adjusted: Vector3 = live_plan.approach(near, near, 7.6, 0.0)
	check(live_plan.gap(adjusted, near) >= 1.75, "clear space for short reception")
	var home = ctl._team_script.new()
	home.setup(r, 1)
	var state = {"live":true,"serve_done":true,"touch_side":1,"touch_count":1,"ball":r.ball,"last_toucher":home.players[5]}
	check(home.second(state,home.players[2],Vector3(1,0,2),1.0,true)==home.setter, "claim before human call")
	check(home.second(state,human,Vector3(1,0,2),1.0,true)==human and not home.setter_has_ball(state), "teammate human is respected")
	check(home.second(state,home.players[2],Vector3(1,0,2),1.0,true)==home.setter, "human yields same pass")
	state.touch_count = 2
	check(not home.setter_has_ball(state), "release on new touch")
	priority_checked = true

func _physics_process(_dt):
	if not is_instance_valid(sim): return
	steps += 1
	var r = sim._rally
	if not requested:
		# The menu remains available but the match controller must stay idle.
		if steps == 50:
			check(not ctl.active and not ctl.is_physics_processing() and ctl._brains.is_empty(), "no AI attached on normal startup")
			check(sim._net_role == 0 and r.team_size == 6 and r.players.size() == 12, "offline 6v6")
			check(r.bots.size() == 11 and is_same(sim._bots, r.bots), "11 CPU teammates and opponents")
			var stock = load("res://game/bot/team_bot.gd")
			check(stock != null and r.bots.values().all(func(bot): return bot.get_script() == stock), "stock CPU brains")
			default_verified = true
			get_tree().quit()
		return
	if steps == 50: verify()
	if steps < 51 or known.size() != 2: return
	# At the change of ends the game's player objects keep their slots but
	# switch team_side. Allow the controller's off-court roster check to run.
	if ctl.setters.is_empty() and not r.live and sim._phase == 2 and leaving_ends < 32:
		leaving_ends += 1
		return
	if ctl.setters != known:
		var exchanged: bool = ctl.setters.size() == 2 and ctl.setters[0] == known[1] and ctl.setters[1] == known[0]
		if not exchanged:
			check(false, "identity lost")
			get_tree().quit()
			return
		var stable := true
		for group in ctl.teams.values():
			stable = stable and role_positions(group)
			for q in group.players: stable = stable and group.roles[q] == initial_roles.get(q,"")
		check(stable, "same players and roles, mirrored defense after change of ends")
		switches += 1
		out(["switch-ends",steps,switches,leaving_ends])
		leaving_ends = 0
		known = ctl.setters.duplicate()
	var p = known[1]
	var slot = r.court_slot(p)
	if slot != last_rot:
		last_rot = slot
		out(["rotation",steps,slot,ctl.setters == known])
	if r.serve_side != p.team_side and not r.serve_done and sim._phase in [3,4]:
		var anchor = ctl.teams[-1].formation(p, 7.6, 13.6, 0.0)
		if ctl.teams[-1].gap(r.bots[p]._move_target, anchor) < 0.3:
			formation_seen = true
	if not r.live or not r.serve_done: return
	# Isolate the covered-serve check from the native server's random aim.
	# Feed just one deep serve towards OH1 after it legally crosses the net.
	# All movement, reception, setting and later rallies still use the stock
	# simulation. A serve directly at S is separately tested in verify_team_calls.
	if target_rot == 3 and not fed_receive and p.team_side == -1 and slot == 4 \
			and r.serve_side == 1 and r.serve_crossed and not r.serve_received and r.ball.global_position.z < -0.65:
		fed_receive = true
		out(["covered serve", steps, p.position.z])
		r.ball.global_position = Vector3(-0.65,4.2,-0.85)
		r.ball.vel = Vector3(-3.5,4.4,-7.6)
		r.ball.float_serve = false
		r.ball.curve = 0
		r.ball.strike_seq += 1
	if not marker_seen and ctl._markers.size() == 12 and ctl._markers[1].is_visible_in_tree():
		ctl.setters_only = true
		ctl._process(0.01)
		check(ctl._markers.slice(2).all(func(tag): return not tag.visible), "S only hides non-setters")
		ctl.setters_only = false
		ctl._process(0.01)
		check(ctl._markers.slice(2).any(func(tag): return tag.visible), "non-setters visible in full view")
		marker_seen = true
		out(["marker",ctl._markers[1].position,sim.get_viewport().get_visible_rect().size])
	if slot >= 3 and r.serve_side != p.team_side:
		if start_z == 0: start_z = absf(p.position.z)
		closest = minf(closest, absf(p.position.z))
	if r.serve_side != p.team_side and not r.serve_received and r.bots[p]._covered:
		assigned_cover = true
		if slot >= 3 and absf(p.position.z) < start_z - 0.85: approach_before_pass = true
	for team in ctl.teams.values():
		if not team.setter_has_ball(r): continue
		var s = team.setter
		var k = r.ball.strike_seq
		var z := absf(s.position.z)
		if prev_flights.get(s, -1) != k:
			peaks[s] = z
			prev_flights[s] = k
		if not team.outlets.is_empty() and active_plans.get(s, -1) != k:
			clears += 1
			active_plans[s] = k
		if not team.outlets.is_empty():
			for q in team.outlets:
				for other in team.outlets:
					if q == other: continue
					min_separation = minf(min_separation, team.gap(team.outlets[q], team.outlets[other]))
		peaks[s] = minf(z, peaks[s])
		if z > peaks[s] + 1.5:
			retreats += 1
			peaks[s] = z
	if not priority_checked and r.touch_count == 1 and r.touch_side == p.team_side and r.last_toucher != p and sim._bots[p]._available(p):
		check_choices(r, p)
	if r.last_toucher == null or r.last_toucher == last_touch: return
	var prev = last_touch
	last_touch = r.last_toucher
	if r.touch_count != 2: return
	var s = known[0] if known[0].team_side == r.touch_side else known[1]
	seconds += 1
	if last_touch == s: hits_s += 1
	elif last_touch.is_bot and prev != s: handoffs += 1
	if r.court_slot(s) >= 3 and last_touch == s: backs += 1
	if prev == s and last_touch != s: substitutions += 1
	out(["second",steps,r.court_slot(s),last_touch == s,prev == s])

func _exit_tree():
	if report == null: return
	if not requested:
		if default_verified and not failed: out("TEST OK default")
		report.close()
		return
	out(["depth",start_z,closest,"seconds",seconds,"back-row setter touches",backs,"fallbacks",substitutions])
	check(steps > 700 and seconds > 0, "live rally")
	check(leaving_ends == 0, "controller attached after side changes")
	check(priority_checked, "decision coverage")
	check(formation_seen, "in-game serve receive anchor")
	if target_rot == 3:
		check(fed_receive, "covered serve delivered to the back row")
		check(backs > 0, "setter completes second touch after starting in the back row")
		check(assigned_cover and approach_before_pass, "approach during covered reception")
	check(marker_seen, "S marker visible in the scene tree")
	if target_rot == 3: check(start_z > 5.0 and closest < 4.5, "back-row approach")
	out(["stats",target_rot,"S",hits_s,"of",seconds,"cover",assigned_cover,"early",approach_before_pass,"clears",clears,"retreats",retreats,"min space",min_separation if min_separation < 99 else null,"CPU relief",handoffs])
	if not failed: out("TEST OK menu" if via_menu else "TEST OK fixed-setter")
	report.close()
