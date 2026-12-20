extends Node
# Only replace the stock CPU brains in opted-in local 6v6 games.
const VERSION := "1.4.1"
const START_FLAG := "--jv-fixed-setter"
const PCK_SHA := "5427b9905694aeba0b0130c7756696ff00553082b1804aac4c4ec790806de27d"
const BOT_PATH := "res://game/bot/team_bot.gd"
var active := false
# A session preference. An empty role preserves the CPU-led automatic lineup.
var player_role := ""
var home_level := 0
var away_level := 0
var preview_on := true
var skip_intro := true
var attributes_on := true
var back_attacks := true
var attributes
var _intro_skipped := false
# Follow the first local player, including a change of ends between sets.
var _team_reference: Player
var selector: CanvasLayer
var markers_on := true
var setters: Array = []
var teams := {}
var setters_only := false
var _team_script: Script
var _subjects := []
var _rects: Array[Rect2] = []
var _originals := {}
var _brains := {}
var _state_fields: Array = []
var _main: Node
var _net: Node
var _custom: Script
var _layer: CanvasLayer
var _notice: Label
var _preview_label: Label
var _arrow: Polygon2D
var _target: Player
var _pass_by: Player
var _pass_id := -1
var _pass_frame := 0
var _ready_frame := -1
var _preparing := false
var _prepared_id := -1
var _sent_id := -1
var _markers: Array = []
var _timeout := 0.0
var _retry := 0.0
var _log := SessionLog.new()
var _last_strike := -1
var _last_takeoff := -1
var _waiting := ""

# Only fixed event fields and our own script locations. Never copy engine messages,
# user paths, player names, input or other mods' output into the report.
class SessionLog extends Logger:
	const CURRENT := "user://fixedsetter.log"
	const PREVIOUS := "user://fixedsetter.previous.log"
	var folder: String
	var stream: FileAccess
	var lock := Mutex.new()
	var errors := {}
	var registered := false

	func start(base: String) -> void:
		folder = base
		_rotate()
		if stream:
			OS.add_logger(self)
			registered = true

	func _rotate() -> void:
		stream = null
		var dir := DirAccess.open("user://")
		if not dir: return
		if dir.file_exists(CURRENT) and dir.rename(CURRENT, PREVIOUS) != OK: return
		stream = FileAccess.open(CURRENT, FileAccess.WRITE)

	func record(event: String) -> void:
		lock.lock()
		if stream and stream.get_position() >= 131072: _rotate()
		if stream:
			stream.store_line(Time.get_datetime_string_from_system(true) + "Z " + event)
			stream.flush()
			if stream.get_error() != OK: stream = null
		lock.unlock()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
			_notify: bool, kind: int, traces: Array[ScriptBacktrace]) -> void:
		if file.get_base_dir() != folder:
			file = ""
			for trace in traces:
				for i in trace.get_frame_count():
					if trace.get_frame_file(i).get_base_dir() == folder:
						file = trace.get_frame_file(i)
						line = trace.get_frame_line(i)
						break
				if not file.is_empty(): break
		if file.get_file() not in ["bootstrap.gd", "brain.gd", "selector.gd", "team.gd", "attributes.gd"]: return
		var category := "other"
		for token in ["Parse", "Compile", "Invalid", "null", "freed", "index", "load"]:
			if code.containsn(token) or rationale.containsn(token):
				category = token
				break
		var event := "error file=%s line=%d type=%d category=%s" % [file.get_file(), line, kind, category]
		if not lock.try_lock(): return
		if errors.size() < 64 and not errors.has(event):
			errors[event] = true
			record(event)
		lock.unlock()

func _ready() -> void:
	set_physics_process(false)
	set_process(false)
	set_process_input(false)
	_log.start(get_script().resource_path.get_base_dir())
	var engine := Engine.get_version_info()
	_log.record("start version=%s godot=%d.%d.%d" % [VERSION, engine.major, engine.minor, engine.patch])
	var pck := OS.get_executable_path().get_basename() + ".pck"
	if FileAccess.get_sha256(pck) != PCK_SHA:
		_log.record("disabled reason=game_build")
		push_warning("[VolleyTactics] Game build changed, leaving original AI in place.")
		return
	_net = get_node_or_null("/root/Net")
	process_physics_priority = -50
	var profiles = load(get_script().resource_path.get_base_dir().path_join("attributes.gd"))
	if not profiles or not profiles.can_instantiate():
		_log.record("disabled reason=attributes")
		return
	attributes = profiles.new()
	add_child(attributes)
	var ui = load(get_script().resource_path.get_base_dir().path_join("selector.gd"))
	if not ui or not ui.can_instantiate():
		_log.record("disabled reason=selector")
		return
	selector = ui.new()
	add_child(selector)
	select_mode(START_FLAG in OS.get_cmdline_user_args())

func _exit_tree() -> void:
	if _log.registered: OS.remove_logger(_log)
	_log.record("exit")

func select_mode(use_setter: bool) -> void:
	if not _brains.is_empty(): _detach()
	active = use_setter
	_retry = 0.0
	set_physics_process(active)
	_log.record("mode fixed=%s requested=%s setters_only=%s" % [active, player_role if player_role else "auto", setters_only])
	_log.record("levels home=%d away=%d" % [home_level, away_level])
	print("[VolleyTactics] v", VERSION, " menu mode: ", "fixed setter" if active else "stock")

func _eligible(m: Node) -> bool:
	if not is_instance_valid(m) or not is_instance_valid(_net) or _net.in_match != false:
		return false
	if not m.is_inside_tree() or m.is_queued_for_deletion(): return false
	if m.get_script() == null or m.get_script().resource_path != "res://game/main/main.gd":
		return false
	if m._net_role != 0 or m._practice != null or m._built_size != 6 or m._rally == null:
		return false
	var r = m._rally
	return not r.practice and r.team_size == 6 and r.players.size() == 12 and is_same(r.bots, m._bots)

func _physics_process(delta: float) -> void:
	if _brains.is_empty():
		_retry -= delta
		if _retry <= 0:
			_retry = 0.35
			var m := get_node_or_null("/root/Main")
			if _eligible(m):
				_attach(m)
		return
	if not _eligible(_main) or _main.is_queued_for_deletion() or _main._bots.size() != _brains.size():
		_detach()
		return
	# Phase.INTRO only. Leave the original countdown, replays, settings and
	# all non-participating matches alone.
	if active and skip_intro and not _intro_skipped and _main._phase == 0 and not _main._intro_skipping:
		_intro_skipped = true
		_main._skip_intro()
		_log.record("intro skipped")
	for plan in teams.values():
		if not plan.sync(_main._rally):
			_detach()
			return
		if active and not plan.call_result.is_empty():
			_call_notice(plan.call_result, plan)
			plan.call_result = ""
	for p in _brains:
		if not is_instance_valid(p) or _main._bots.get(p) != _brains[p] or not p.is_bot or p.vacant:
			_detach()
			return
	var r = _main._rally
	if active and attributes_on: attributes.begin_step()
	if _target != null: _update_preview(r)
	if _target == null or _preparing:
		if not _prepare(r) and _preparing: _clear_preview()
	if active and r.live and r.touch_count == 1 and teams.has(r.touch_side) and r.ball \
			and r.ball.strike_seq != _last_takeoff:
		var setter: Player = teams[r.touch_side].setter
		if _brains.has(setter) and _brains[setter]._jump_pass == r.ball.strike_seq and setter.global_position.y > 0.35:
			_last_takeoff = r.ball.strike_seq
			_log.record("jump_attempt side=%d" % r.touch_side)
	if active and r.live and r.ball and r.ball.strike_seq != _last_strike:
		_last_strike = r.ball.strike_seq
		var q = r.last_toucher
		if is_instance_valid(q) and teams.has(q.team_side) and teams[q.team_side].roles.has(q):
			var plan = teams[q.team_side]
			_log.record("touch set=%d plus=%d minus=%d side=%d role=%s zone=%d count=%d kind=%d" % [
				_main._set_number, _main._scores[1], _main._scores[-1], q.team_side,
				plan.roles[q], plan.zones[q], r.touch_count, r.last_touch_kind])
			if q.is_bot and not r.serve_received and r.touch_count == 1:
				var style := "standing"
				if q.global_position.y > 0.5: style = "float" if r.ball.float_serve else "drive"
				_log.record("serve side=%d type=%s speed10=%d" % [q.team_side, style, roundi(r.ball.vel.length() * 10.0)])
			elif q.is_bot and r.serve_received and r.touch_count == 3 and r.last_touch_kind == 3:
				_log.record("spike side=%d role=%s level=%d charge100=%d power100=%d momentum100=%d speed10=%d" % [
					q.team_side, plan.roles[q], _brains[q].level, roundi(q.last_touch_charge * 100),
					roundi(q.last_touch_power * 100), roundi(r.ball.last_hit_momentum * 100), roundi(r.ball.vel.length() * 10)])
			elif q == plan.setter and q.is_bot and r.touch_count == 2 and r.last_touch_kind == 2 and q.global_position.y > 0.5:
				_log.record("jump_set side=%d height100=%d" % [q.team_side, roundi(q.global_position.y * 100.0)])

func _wait_for(reason: String) -> void:
	if _waiting != reason:
		_waiting = reason
		_log.record("waiting reason=" + reason)

func _copy_state(src, dst) -> void:
	for key in _state_fields:
		dst.set(key, src.get(key))

func _attach(m: Node) -> void:
	var r = m._rally
	if not _team_script:
		_team_script = load(get_script().resource_path.get_base_dir().path_join("team.gd"))
		if not _team_script or not _team_script.can_instantiate():
			_log.record("disabled reason=team")
			push_warning("[VolleyTactics] Cannot load team.gd, leaving original AI in place.")
			set_physics_process(false)
			return
	var plans := {}
	for side in [1, -1]:
		var plan = _team_script.new()
		plan.back_enabled = back_attacks
		plan.attack_event = _log.record
		if not plan.setup(r, side, m.player, player_role):
			_wait_for("lineup")
			return
		plans[side] = plan
		for p in plan.players:
			if p.is_bot and (not r.bots.has(p) or r.bots[p].get_script().resource_path != BOT_PATH):
				_wait_for("nonstandard_bot")
				return
	if not _custom:
		_custom = load(get_script().resource_path.get_base_dir().path_join("brain.gd"))
		if not _custom or not _custom.can_instantiate():
			_log.record("disabled reason=brain")
			push_warning("[VolleyTactics] Cannot load brain.gd, leaving original AI in place.")
			set_physics_process(false)
			return
		for prop in load(BOT_PATH).get_script_property_list():
			if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
				_state_fields.append(prop.name)
	var replacements := {}
	if is_instance_valid(m.player): _team_reference = m.player
	var home := 1
	if is_instance_valid(_team_reference) and r.players.has(_team_reference):
		home = _team_reference.team_side
	for p in r.bots:
		if not is_instance_valid(p) or not p.is_bot or not r.players.has(p): return
		var sub = _custom.new()
		_copy_state(r.bots[p], sub)
		sub.member = p
		sub.plan = plans[p.team_side]
		sub.fixed_setter = sub.plan.setter
		sub.match_node = m
		sub.net_node = _net
		sub.enabled = active
		sub.level = home_level if p.team_side == home else away_level
		replacements[p] = sub
	_main = m
	_intro_skipped = false
	if preview_on and is_instance_valid(m.player) and not m.player.is_bot:
		plans[m.player.team_side].announce = _announce
	_main.tree_exiting.connect(_match_leaving, CONNECT_ONE_SHOT)
	teams = plans
	setters = [teams[1].setter, teams[-1].setter]
	_originals = r.bots.duplicate()
	_brains = replacements
	attributes.attach(teams)
	_log.record("attributes enabled=%s" % attributes_on)
	_log.record("rear enabled=%s" % back_attacks)
	_waiting = ""
	_last_strike = -1
	_last_takeoff = -1
	_log.record("levels home=%d away=%d side=%d" % [home_level, away_level, home])
	var role: String = teams[1].roles.get(m.player, teams[-1].roles.get(m.player, "none"))
	_log.record("attach mode=6v6 bots=%d role=%s setter_plus=%d setter_minus=%d" % [
		_brains.size(), role, teams[1].zones[setters[0]], teams[-1].zones[setters[1]]])
	for p in _brains:
		r.bots[p] = _brains[p]
	_show_ui()
	set_process(true)
	set_process_input(true)
	print("[VolleyTactics] Offline 6v6, initial setter slots ", [r.slots[setters[0]], r.slots[setters[1]]])

func _match_leaving() -> void:
	# A scene change can free the player keys before the next physics tick.
	# Drop the dictionaries while Main and its roster are still alive.
	_log.record("match leaving")
	_team_reference = null
	_detach()

func _detach() -> void:
	_log.record("detach")
	attributes.detach()
	_clear_preview()
	_prepared_id = -1
	_preview_label = null
	_arrow = null
	if is_instance_valid(_main) and _main.tree_exiting.is_connected(_match_leaving):
		_main.tree_exiting.disconnect(_match_leaving)
	for p in _brains:
		if not is_instance_valid(p): continue
		_brains[p].enabled = false
		if is_instance_valid(_main) and _main._bots.get(p) == _brains[p]:
			_copy_state(_brains[p], _originals[p])
			_main._bots[p] = _originals[p]
	setters.clear()
	teams.clear()
	_subjects.clear()
	_brains.clear()
	_originals.clear()
	_main = null
	if is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null
	_notice = null
	_markers.clear()
	set_physics_process(active)
	set_process(false)
	set_process_input(false)

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo: return
	if event.keycode not in [KEY_F7, KEY_X]: return
	if not _eligible(_main) or _brains.is_empty(): return
	if event.keycode == KEY_X:
		if not active or event.alt_pressed or event.meta_pressed or get_tree().paused: return
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit: return
		var p: Player = _main.player
		if not is_instance_valid(p) or p.is_bot or not teams.has(p.team_side): return
		var plan = teams[p.team_side]
		var status: String = plan.call_for_set(p, _main._rally) if _main._phase == 4 else "wait"
		_call_notice(status, plan)
		get_viewport().set_input_as_handled()
		return
	if event.shift_pressed:
		markers_on = not markers_on
	else:
		active = not active
		_clear_preview()
		for plan in teams.values():
			plan.cancel_call()
			plan.cancel_back()
			plan.cancel_pin()
			plan.runner = null
			plan.clear()
		for sub in _brains.values():
			sub.enabled = active
			sub._think_timer = 0.0
	_log.record("toggle fixed=%s markers=%s" % [active, markers_on])
	_notify()
	get_viewport().set_input_as_handled()

const REAR := {2:"后二", 3:"后三"}
const JUMP_PREFIX := "跳传 · "

func _lane_name(lane: int, rear: bool) -> String:
	return REAR[lane] if rear else "%d 号位" % lane

func _preview_text(line: String) -> void:
	_preview_label.text = line
	_preview_label.reset_size()
	_preview_label.position = Vector2((get_viewport().get_visible_rect().size.x - _preview_label.size.x) * 0.5, 89)

# Read the current first pass only. Do not call hitter() or start_set()
# here: a preparation cue must not roll the AI again or close the X window.
func _prepare(r) -> bool:
	if not active or not preview_on or _main._phase != 4 or not r.live or not r.serve_received \
			or r.touch_count != 1 or not is_instance_valid(r.ball): return false
	var human: Player = _main.player
	if not is_instance_valid(human) or human.is_bot or r.touch_side != human.team_side: return false
	var plan = teams[r.touch_side]
	var seq: int = r.ball.strike_seq
	var passer: Player = plan.setter
	if not _brains.has(passer) or plan._set_started == seq or plan.organizer(r) != passer: return false
	var ai = _brains[passer]
	var left: float = ai._remaining(r.ball)
	var showing := _preparing and _pass_id == seq and _pass_by == passer
	if left > 0.90 or (not showing and (left < 0.52 or _prepared_id == seq)): return false
	var requested: bool = plan.caller == human
	if requested:
		if plan.called_hitter(r,passer,left,ai._half_w,ai._cx) != human: return false
	elif ai._hitter_strike != seq or ai._hitter != human or not plan.front(human) \
			or not plan._in_time(human,left,ai._half_w,ai._cx): return false
	if showing: return true
	var rear: bool = not plan.front(human)
	var lane: int = plan.called_lane if rear else plan.bases[human]
	_prepared_id = seq
	_preparing = true
	_ready_frame = Engine.get_physics_frames()
	_pass_id = seq
	_sent_id = -1
	_pass_by = passer
	_target = human
	if requested:
		_timeout = 0.0
		_notice.hide()
	_show_play(_lane_name(lane, rear), Color("ffda76"), true)
	return true

func _show_play(line: String, tint: Color, personal: bool) -> void:
	_preview_label.add_theme_font_size_override("font_size", 29 if personal else 25)
	_preview_text(line)
	_preview_label.add_theme_color_override("font_color", tint)
	_arrow.color = tint
	_preview_label.show()

func _announce(passer: Player, target: Player, lane: int, kind: String) -> void:
	if not active or not preview_on or not _eligible(_main) or _main._phase != 4: return
	var human: Player = _main.player
	if not is_instance_valid(human) or human.is_bot or human.team_side != passer.team_side: return
	var seq: int = _main._rally.ball.strike_seq
	var same := seq == _pass_id and target == _target and passer == _pass_by
	if same and not _preparing: return
	if not same: _ready_frame = -1
	_preparing = false
	_pass_id = seq
	_sent_id = -1
	_pass_frame = Engine.get_physics_frames()
	_pass_by = passer
	_target = target
	var role: String = teams[human.team_side].roles[target]
	var tint := Color("76efd0") if target == human else Color("ffda76") if kind == "quick" else Color("b6e5ff")
	var play := _lane_name(lane, kind == "rear")
	if _brains.has(passer) and _brains[passer]._jump_charging: play = JUMP_PREFIX + play
	_show_play(play, tint, target == human)
	_log.record("preview kind=%s lane=%d role=%s" % [kind,lane,role])

func _update_preview(r) -> void:
	if not active or not preview_on or _main._phase != 4 or not r.live or not r.serve_done \
			or not is_instance_valid(_target) or not is_instance_valid(_pass_by) or r.touch_side != _target.team_side:
		_clear_preview()
		return
	var seq: int = r.ball.strike_seq
	if r.touch_count == 1 and seq == _pass_id and _sent_id < 0:
		if teams[r.touch_side].owner != _pass_by:
			_clear_preview()
		elif _preview_label.text.begins_with(JUMP_PREFIX) and _pass_by.grounded() \
				and not _brains[_pass_by]._jump_charging:
			_preview_text(_preview_label.text.trim_prefix(JUMP_PREFIX))
		return
	if _preparing or r.touch_count != 2 or r.last_toucher != _pass_by or r.last_touch_kind != 2 or (_sent_id >= 0 and seq != _sent_id):
		_clear_preview()
		return
	if _sent_id < 0:
		_sent_id = seq
		if _ready_frame >= 0:
			_log.record("preview ready_ticks=%d" % (Engine.get_physics_frames() - _ready_frame))
		_log.record("preview lead_ticks=%d" % (Engine.get_physics_frames() - _pass_frame))

func _clear_preview() -> void:
	_preparing = false
	_ready_frame = -1
	_target = null
	_pass_by = null
	_pass_id = -1
	_sent_id = -1
	if is_instance_valid(_preview_label): _preview_label.hide()
	if is_instance_valid(_arrow): _arrow.hide()

func _call_notice(status: String, plan) -> void:
	_log.record("call status=" + status)
	# Keep a single stable lane label through the call and the actual set.
	if _target == _main.player and status in ["requested", "target", "sent"]:
		_timeout = 0.0
		_notice.hide()
		return
	var rear: bool = plan.called_lane != 0 and not plan.front(_main.player)
	var lane := _lane_name(plan.called_lane if rear else plan.bases.get(_main.player, 0), rear)
	_timeout = 1.7
	_notice.add_theme_font_size_override("font_size", 24)
	_notice.text = {
		"requested":"已要球", "target":lane, "sent":lane,
		"late":"二传已出手，下次请早一点", "wait":"等对方发球或回球后再要球",
		"role":"二传负责组织，攻手可要球",
		"back":"后排由主攻或接应要球" if back_attacks else "后排进攻已关闭",
		"line":"请退到进攻线后再按 X",
		"rescue":"没能按要求传球", "far":"离进攻位太远", "expired":"要球已超时，请再按 X"
	}[status]
	_notice.reset_size()
	_notice.position = Vector2((get_viewport().get_visible_rect().size.x - _notice.size.x) * 0.5, 148 if _target else 102)
	_notice.show()

func _label(size_px: int, color: Color) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color("101622"))
	label.add_theme_constant_override("outline_size", 6)
	_layer.add_child(label)
	return label

func _show_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 24
	add_child(_layer)
	_notice = _label(18, Color.WHITE)
	if selector._font: _notice.add_theme_font_override("font", selector._font)
	_preview_label = _label(25, Color.WHITE)
	if selector._font: _preview_label.add_theme_font_override("font", selector._font)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("102139ed")
	bg.set_corner_radius_all(10)
	bg.set_content_margin_all(8)
	_preview_label.add_theme_stylebox_override("normal", bg)
	_preview_label.add_theme_constant_override("outline_size", 1)
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_preview_label.hide()
	_arrow = Polygon2D.new()
	_arrow.polygon = PackedVector2Array([Vector2(-11,0),Vector2(11,0),Vector2(0,13)])
	_layer.add_child(_arrow)
	_arrow.hide()
	# Reserve the first two labels for the setters, including when other tags overlap.
	_subjects = setters.duplicate()
	for plan in teams.values():
		for p in plan.players:
			if p != plan.setter: _subjects.append(p)
	for p in _subjects:
		var primary := setters.has(p)
		var tint := Color("6ff1fc") if p.team_side == 1 else Color("ffcf5f")
		var tag := _label(20 if primary else 15, tint if primary else tint.lightened(0.28))
		tag.text = teams[p.team_side].roles[p]
		tag.reset_size()
		tag.hide()
		_markers.append(tag)
	_notify()

func _notify() -> void:
	_timeout = 3.5
	_notice.add_theme_font_size_override("font_size", 18)
	_notice.position = Vector2(20, 68)
	var labels := "S" if setters_only else "S / OH / MB / OP"
	_notice.text = "Fixed Setter   %s   [F7]     %s   %s   [Shift+F7]" % ["ON" if active else "OFF", labels, "ON" if markers_on else "OFF"]
	_notice.show()

func _process(delta: float) -> void:
	if not is_instance_valid(_layer): return
	_layer.visible = is_instance_valid(_main) and _main._net_role == 0 and not _net.in_match
	if not _layer.visible: return
	_timeout -= delta
	_notice.visible = _timeout > 0.0
	var cam := _main.get_viewport().get_camera_3d()
	_arrow.visible = markers_on and is_instance_valid(_target) and is_instance_valid(cam) and _target.is_visible_in_tree()
	if _arrow.visible:
		var tip := _target.global_position + Vector3.UP * 2.85
		_arrow.visible = not cam.is_position_behind(tip)
		if _arrow.visible: _arrow.position = cam.unproject_position(tip) - Vector2(0,32)
	_rects.clear()
	if _arrow.visible: _rects.append(Rect2(_arrow.position - Vector2(12,1), Vector2(24,15)))
	var bounds := get_viewport().get_visible_rect()
	for i in _subjects.size():
		var p = _subjects[i]
		var tag: Label = _markers[i]
		tag.visible = false
		if not active or not markers_on or not is_instance_valid(cam) or not is_instance_valid(p): continue
		if setters_only and i >= 2: continue
		if _main._phase not in [1, 3, 4] or not p.is_visible_in_tree(): continue
		var loc: Vector3 = p.global_position + Vector3.UP * 2.85
		if cam.is_position_behind(loc): continue
		var rect := Rect2(cam.unproject_position(loc) - tag.size * 0.5, tag.size)
		# Move overlapping labels up by at most one row, never obscure S.
		if _overlap(rect):
			rect.position.y -= tag.size.y + 4
		if not bounds.intersects(rect) or (i >= 2 and _overlap(rect)): continue
		_rects.append(rect.grow(2))
		tag.position = rect.position
		tag.visible = true

func _overlap(rect: Rect2) -> bool:
	for other in _rects:
		if rect.intersects(other): return true
	return false
