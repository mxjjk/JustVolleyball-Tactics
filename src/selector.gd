extends CanvasLayer
# Mount in the standard local match header only. Other pages share this menu scene.
const MENU := "res://game/ui/menu.gd"
const INK := Color("14233d")
const MINT := Color("76efd0")
const WHITE := Color("f4f8ff")
const MUTED := Color("b8c9df")
var menu: Node
var entry: Button
var overlay: ColorRect
var stock: Button
var fixed: Button
var confirm: Button
var mode_tip: Label
var _fixed := false
var _setters_only := false
var scope: Button
var preview_button: Button
var intro_button: Button
var attributes_button: Button
var stats_label: Label
var _attributes := true
var back_button: Button
var _back := true
var _preview := true
var _skip_intro := true
const POSITIONS := {
	"": ["自动", "沿用原有分配，常规单人开局为主攻 OH1。"],
	"OH1": ["主攻 OH", "前排打 4 号位，后排守 6 号位。"],
	"MB1": ["副攻 MB", "前排去 3 号位进攻、并拦，后排守 5 号位。"],
	"OP": ["接应 OP", "前排打 2 号位，后排守 1 号位。二传接一传时准备补传。"],
	"S": ["二传 S", "自己跑到网前传第二球。前排守 2 号位，后排守 1 号位。"]
}
var role_buttons := {}
const LEVELS := ["跟随游戏", "进阶", "精英", "大师"]
var level_buttons := []
var _levels := [0, 0]
var role_tip: Label
var _pending := ""
var _font: Font
var _resume_mode := Node.PROCESS_MODE_INHERIT
var _focus: Control
var _tries := 0
var _full_size := false

func _ready() -> void:
	layer = 86
	set_process(false)
	set_process_input(false)
	get_tree().root.child_entered_tree.connect(_scene_entered)
	for scene in get_tree().root.get_children():
		_scene_entered(scene)

func _scene_entered(scene: Node) -> void:
	if scene.get_script() == null or scene.get_script().resource_path != MENU: return
	menu = scene
	menu.tree_exiting.connect(_leave.bind(scene), CONNECT_ONE_SHOT)
	_tries = 0
	set_process(true)

func _leave(scene: Node) -> void:
	if scene != menu: return
	_close()
	if is_instance_valid(overlay):
		overlay.queue_free()
	overlay = null
	role_buttons.clear()
	level_buttons.clear()
	role_tip = null
	menu = null
	entry = null
	set_process(false)
	set_process_input(false)

func _process(_delta: float) -> void:
	if not is_instance_valid(menu): return
	if not is_instance_valid(entry):
		_tries += 1
		if _tries > 180:
			set_process(false)
			push_warning("[VolleyTactics] Local match header not found.")
			return
		# The online room uses the same panel class. Only bind the instance
		# belonging to Local > Standard, without relying on translated text.
		var page: Control = menu.get("_local")
		var lobby: Control = menu.get("_local_panel")
		if not is_instance_valid(page) or not is_instance_valid(lobby) or not page.is_ancestor_of(lobby): return
		var title: Label = lobby.get("_title")
		if not is_instance_valid(title) or not title.get_parent() is HBoxContainer: return
		_add_entry(title.get_parent(), title.get_theme_font("font"))
	if is_instance_valid(overlay) and overlay.visible and not _local_visible():
		_close()
	if _full_size != (menu._local_size == 6):
		_refresh_entry()

func _local_visible() -> bool:
	return is_instance_valid(menu) and not menu.is_queued_for_deletion() \
		and is_instance_valid(entry) and entry.is_visible_in_tree() \
		and menu._visible_page() == menu._local and not get_node("/root/Net").in_match

func _visibility_changed() -> void:
	var shown := is_instance_valid(entry) and entry.is_visible_in_tree()
	set_process(shown)
	set_process_input(shown)
	if shown:
		_refresh_entry()
	elif is_instance_valid(overlay) and overlay.visible:
		_close()

func _add_entry(row: HBoxContainer, font: Font) -> void:
	_font = font
	if not _font.has_char(0x4e8c):
		var fallback := SystemFont.new()
		fallback.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei"])
		_font = fallback
	# Use the existing flexible spacer, leaving the court and roster in place.
	entry = _button("", 16, 35)
	entry.name = "SetterMode"
	entry.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(entry)
	entry.pressed.connect(_open)
	entry.visibility_changed.connect(_visibility_changed)
	_visibility_changed()

func _refresh_entry() -> void:
	if not is_instance_valid(entry): return
	_full_size = menu._local_size == 6
	var on: bool = get_parent().active
	var role: String = get_parent().player_role
	var mode := "固定二传" if on else "原版 AI"
	if on and role != "": mode += " · " + str(POSITIONS[role][0])
	if on and not _full_size: mode += "  (仅 6v6)"
	entry.text = "二传设置  ·  %s    [F6]" % mode
	# Match the light blue rule controls on the white local match card.
	var enabled := on and _full_size
	for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		var hot: bool = state in ["hover", "pressed", "hover_pressed"]
		var bg := Color("3276f6") if enabled else Color("eff4ff")
		if hot: bg = Color("245fd4") if enabled else Color("dce9ff")
		var style := _style(bg, 18)
		if state == "focus": style = _style(Color.TRANSPARENT, 18, Color("173f92"))
		style.content_margin_left = 15
		style.content_margin_right = 15
		entry.add_theme_stylebox_override(state, style)
		var key: String = "font_color" if state == "normal" else "font_" + state + "_color"
		entry.add_theme_color_override(key, Color.WHITE if enabled else Color("245fcf"))

func _style(bg: Color, radius: int, edge := Color.TRANSPARENT) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(radius)
	style.set_border_width_all(2)
	style.border_color = edge
	return style

func _skin(btn: Button, selected: bool) -> void:
	var fg := INK if selected else WHITE
	for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		var hot: bool = state in ["hover", "hover_pressed", "pressed"]
		var bg := MINT if selected else Color("263c5b")
		if hot: bg = bg.lightened(0.13)
		var style := _style(bg, 10, MINT if hot or selected else Color("48607e"))
		if state == "focus":
			style = _style(Color.TRANSPARENT, 10, WHITE)
		btn.add_theme_stylebox_override(state, style)
		var key: String = "font_color" if state == "normal" else "font_" + state + "_color"
		btn.add_theme_color_override(key, fg)
	btn.add_theme_constant_override("outline_size", 0)

func _button(title: String, size_px: int, height: float) -> Button:
	var btn := Button.new()
	btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	btn.text = title
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.custom_minimum_size.y = height
	btn.add_theme_font_override("font", _font)
	btn.add_theme_font_size_override("font_size", size_px)
	_skin(btn, false)
	return btn

func _label(parent: Control, title: String, px: int, tint: Color) -> Label:
	var l := Label.new()
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.text = title
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", tint)
	parent.add_child(l)
	return l

func _build_panel() -> void:
	overlay = ColorRect.new()
	overlay.color = Color("081323b8")
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card := PanelContainer.new()
	var style := _style(INK, 20, Color("496381"))
	style.set_content_margin_all(16)
	card.add_theme_stylebox_override("panel", style)
	center.add_child(card)
	var body := VBoxContainer.new()
	body.custom_minimum_size.x = 538
	body.add_theme_constant_override("separation", 6)
	card.add_child(body)
	var bar := HBoxContainer.new()
	body.add_child(bar)
	_label(bar, "本地比赛   /   仅满员 6v6 生效     v" + get_parent().VERSION, 18, MINT)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	var close := _button("返回   Esc", 16, 34)
	close.custom_minimum_size.x = 106
	bar.add_child(close)
	close.pressed.connect(_close)
	var modes := HBoxContainer.new()
	modes.add_theme_constant_override("separation", 7)
	body.add_child(modes)
	_label(modes, "战术模式", 17, WHITE).custom_minimum_size.x = 96
	stock = _button("原版 AI", 17, 40)
	fixed = _button("固定二传", 17, 40)
	for btn in [stock, fixed]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		modes.add_child(btn)
	stock.pressed.connect(_pick_mode.bind(false))
	fixed.pressed.connect(_pick_mode.bind(true))
	_label(body, "我的位置", 23, WHITE)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 7)
	body.add_child(row)
	for id in POSITIONS:
		var btn := _button(POSITIONS[id][0], 17, 45)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(btn)
		role_buttons[id] = btn
		btn.pressed.connect(_pick_role.bind(id))
	role_tip = _label(body, "", 16, MINT)
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 14)
	body.add_child(stats)
	attributes_button = _button("", 16, 48)
	attributes_button.custom_minimum_size.x = 134
	stats.add_child(attributes_button)
	attributes_button.pressed.connect(_flip_attributes)
	stats_label = _label(stats, "", 16, WHITE)
	stats_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	for team in 2:
		var options := HBoxContainer.new()
		options.add_theme_constant_override("separation", 7)
		body.add_child(options)
		var title := _label(options, "我方电脑" if team == 0 else "对方电脑", 17, WHITE)
		title.custom_minimum_size.x = 86
		var buttons := []
		for level in LEVELS.size():
			var choice := _button(LEVELS[level], 16, 38)
			choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			choice.pressed.connect(_pick_level.bind(team, level))
			options.add_child(choice)
			buttons.append(choice)
		level_buttons.append(buttons)
	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 7)
	body.add_child(toggles)
	preview_button = _button("", 17, 38)
	intro_button = _button("", 17, 38)
	for btn in [preview_button, intro_button]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toggles.add_child(btn)
	preview_button.pressed.connect(_flip_option.bind(true))
	intro_button.pressed.connect(_flip_option.bind(false))
	var extras := HBoxContainer.new()
	extras.add_theme_constant_override("separation", 7)
	body.add_child(extras)
	back_button = _button("", 17, 40)
	scope = _button("", 17, 40)
	for btn in [back_button,scope]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		extras.add_child(btn)
	back_button.pressed.connect(_flip_back)
	scope.pressed.connect(_toggle_scope)
	mode_tip = _label(body, "", 16, MUTED)
	confirm = _button("确定", 20, 46)
	body.add_child(confirm)
	_skin(confirm, true)
	confirm.pressed.connect(_confirm)
	_label(body, "发球后    前排  OH 4   MB 3   S/OP 2      后排  MB 5   OH 6   S/OP 1", 16, WHITE)
	_label(body, "X   要球      ·      F7   切换战术      ·      Shift + F7   切换标记", 16, MINT)

func _pick_role(id: String) -> void:
	_pending = id
	for key in role_buttons:
		_skin(role_buttons[key], key == id)
	_role_text()
	_stat_text()

func _pick_mode(on: bool) -> void:
	_fixed = on
	_skin(fixed, on)
	_skin(stock, not on)
	mode_tip.text = "固定二传下，位置和双方难度生效。仅预告我方传球。" if on else "原版 AI 下只保存设置。选择「固定二传」启用增强功能。"

func _role_text() -> void:
	role_tip.text = POSITIONS[_pending][1]
	if _back:
		match _pending:
			"": role_tip.text = "自动分配职责。后排主攻和接应可在线后按 X 要球。"
			"OH1": role_tip.text = "前排打 4 号位。后排按 X 要后三，跑到中路，在进攻线后起跳。"
			"OP": role_tip.text = "前排打 2 号位。后排在线后按 X 要后二，二传接一传时准备补传。"

func _flip_back() -> void:
	if not _local_visible() or not overlay.visible: return
	_back = not _back
	_option_text()
	_role_text()

func _flip_attributes() -> void:
	if not _local_visible() or not overlay.visible: return
	_attributes = not _attributes
	_stat_text()

func _stat_text() -> void:
	attributes_button.text = "职业属性  ·  " + ("开" if _attributes else "关")
	_skin(attributes_button, _attributes)
	if not _attributes:
		stats_label.text = "双方沿用游戏基础能力\n战术和电脑难度仍然生效"
	elif _pending.is_empty():
		stats_label.text = "双方按场上职责分配属性，基准为 100\n点击位置可查看具体数值"
	else:
		var stats: Array = get_parent().attributes.profile(_pending)
		stats_label.text = ("移速 %d    弹跳 %d    扣力 %d    精度 %d\n拦网 %d    一传 %d    传球 %d    鱼跃 %d") % stats

func _pick_level(team: int, level: int) -> void:
	_levels[team] = level
	for i in LEVELS.size():
		_skin(level_buttons[team][i], i == level)

func _flip_option(preview: bool) -> void:
	if not _local_visible() or not overlay.visible: return
	if preview: _preview = not _preview
	else: _skip_intro = not _skip_intro
	_option_text()

func _option_text() -> void:
	back_button.text = "后排进攻   ·   " + ("开" if _back else "关")
	_skin(back_button, _back)
	preview_button.text = "二传战术预告   ·   " + ("开" if _preview else "关")
	intro_button.text = "跳过球员介绍   ·   " + ("开" if _skip_intro else "关")
	_skin(preview_button, _preview)
	_skin(intro_button, _skip_intro)

func _toggle_scope() -> void:
	if not _local_visible() or not overlay.visible: return
	_setters_only = not _setters_only
	_scope_text()

func _scope_text() -> void:
	scope.text = "头顶标记   ·   %s" % ("仅二传 S" if _setters_only else "全员")

func _open() -> void:
	if not _local_visible() or (overlay != null and overlay.visible): return
	if overlay == null: _build_panel()
	_pick_mode(get_parent().active)
	_setters_only = get_parent().setters_only
	_pick_level(0, get_parent().home_level)
	_pick_level(1, get_parent().away_level)
	_preview = get_parent().preview_on
	_skip_intro = get_parent().skip_intro
	_attributes = get_parent().attributes_on
	_back = get_parent().back_attacks
	_option_text()
	_scope_text()
	_pick_role(get_parent().player_role)
	_focus = get_viewport().gui_get_focus_owner()
	_resume_mode = menu.process_mode
	menu.process_mode = Node.PROCESS_MODE_DISABLED
	overlay.show()
	confirm.grab_focus()

func _confirm() -> void:
	if not _local_visible() or not overlay.visible: return
	var ctl = get_parent()
	ctl.player_role = _pending
	ctl.home_level = _levels[0]
	ctl.away_level = _levels[1]
	ctl.preview_on = _preview
	ctl.skip_intro = _skip_intro
	ctl.attributes_on = _attributes
	ctl.back_attacks = _back
	if ctl.setters_only != _setters_only:
		ctl.setters_only = _setters_only
		ctl.markers_on = true
	ctl.select_mode(_fixed)
	_refresh_entry()
	_close()

func _close() -> void:
	if not is_instance_valid(overlay) or not overlay.visible: return
	overlay.hide()
	if is_instance_valid(menu):
		menu.process_mode = _resume_mode
	if is_instance_valid(_focus) and _focus.is_visible_in_tree() and not menu.is_queued_for_deletion():
		_focus.grab_focus()
	_focus = null

func _input(event: InputEvent) -> void:
	if not _local_visible() or not event is InputEventKey or not event.pressed or event.echo: return
	if overlay != null and overlay.visible:
		if event.keycode != KEY_ESCAPE and event.keycode != KEY_F6: return
		_close()
	elif event.keycode == KEY_F6:
		_open()
	else:
		return
	get_viewport().set_input_as_handled()
