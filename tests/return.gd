extends Node
# Isolated return-to-menu regression. Use the real scene tree and native return.
var report: FileAccess
func out(line):
	report.store_line(str(line))
	report.flush()
func _ready():
	if DisplayServer.get_name() != "headless" or ProjectSettings.get_setting("application/config/name") != "JVSetterLab": return
	if "--test-return" not in OS.get_cmdline_user_args(): return
	report = FileAccess.open(OS.get_executable_path().get_base_dir()+"/report.txt",FileAccess.WRITE)
	call_deferred("start")
func start():
	var tree := get_tree()
	var ctl = get_node_or_null("/root/JVFixedSetter")
	var g = get_node("/root/GameConfig")
	if not ctl: return
	out(["initial", tree.current_scene.name if tree.current_scene else "none"])
	ctl.player_role = "OH1"
	ctl.home_level = 1
	ctl.away_level = 1
	for cycle in 3:
		g.match_intro = cycle != 2
		ctl.skip_intro = cycle != 1
		g.team_size = 6
		g.replay_capture = false
		g.instant_replays = false
		tree.change_scene_to_file("res://game/main/main.tscn")
		await tree.scene_changed
		var game = tree.current_scene
		var intro_ticks := 0
		var countdown := false
		for i in 1600:
			await tree.physics_frame
			if game._phase == 0:
				intro_ticks += 1
				if cycle == 1 and intro_ticks == 80:
					if ctl._intro_skipped or game._intro_skipping: return
					game._skip_intro() # The player can still skip manually.
			if game._phase == 1: countdown = true
			if game._phase == 4: break
		out(["intro",cycle,intro_ticks,ctl._intro_skipped,countdown,game._phase])
		if game._phase != 4 or not countdown or g.match_intro != (cycle != 2): return
		if ctl._intro_skipped != (cycle == 0): return
		if cycle == 0 and (intro_ticks < 1 or intro_ticks >= 80): return
		if cycle == 1 and intro_ticks < 80: return
		if cycle == 2 and intro_ticks > 0: return
		await tree.process_frame
		out(["match",cycle,game.name,ctl._brains.size()])
		if ctl._brains.size() != 11: return
		if cycle == 2:
			# Let the new scene finish initializing before closing the headless game.
			for i in 110: await tree.process_frame
			if ctl._main != game or ctl._brains.size() != 11: return
			break
		# Direct scene launches skip menu startup state. Even without mods a
		# second _go_menu() can be ignored here. Exercise both teardown paths.
		if cycle == 0:
			game._go_menu()
		else:
			tree.change_scene_to_file("res://game/ui/menu.tscn")
		await tree.scene_changed
		for i in 60: await tree.process_frame
		out(["returned",cycle,tree.current_scene.name,ctl._brains.size()])
		if not tree.current_scene.get_script() or tree.current_scene.get_script().resource_path != "res://game/ui/menu.gd": return
		if not ctl._brains.is_empty() or not ctl.teams.is_empty() or ctl._main != null: return
		if not ctl.attributes.profiles.is_empty() or ctl.attributes.is_physics_processing(): return
		if is_instance_valid(ctl._layer) or is_instance_valid(ctl._preview_label) or ctl._target != null: return
		if not is_instance_valid(ctl.selector.entry): return
	out("TEST OK return")
	tree.quit()
