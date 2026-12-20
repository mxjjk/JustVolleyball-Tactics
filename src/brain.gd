extends "res://game/bot/team_bot.gd"
# The base class handles contact timing, attack execution, inputs and physics.
# Approximate height at which a high set reaches a jumper in this game.
const SET_READ_HEIGHT := 4.35

var plan
var member: Player
var fixed_setter: Player
var match_node: Node
var net_node: Node
var enabled := true
var level := 0

# Adjust the current bot only while it generates input. The engine may reapply
# difficulty at a serve. Never compound multipliers or copy them back on detach.
# Targets are relative to an ordinary bot; retain its individual aim/dive traits.
const BASE_THINK := [1.5, 1.0, 0.70]
const BASE_AIM := [1.70, 1.0, 0.55]
const BASE_DIVE := [2.1, 1.3, 0.70]
const THINK := [0.0, 0.61, 0.48, 0.35]
const AIM := [0.0, 0.47, 0.34, 0.22]
const DIVE := [0.0, 0.60, 0.46, 0.32]
const BLOCK_ERROR := [1.0, 0.86, 0.65, 0.42]
const SPECIALTY := [0.0, 0.35, 0.70, 1.0]
var _boost := 0
var decisions := 0
var _serve_plan := Vector3.INF
var _last_serve := Vector3.INF
var _serving_master := false
var _float_choice := false
var _jump_charging := false
var _jump_pass := -1
enum JumpSet { IDLE, WAIT, HOLD, GROUND }
var _jump_stage := JumpSet.IDLE
var _fast_pass := -1
var _fast_time := 0.0
var _fast_aim := Vector3.ZERO

func think(me: Player, allies: Array, opponents: Array, ball: Ball, touch_count: int,
		rally_live: bool, serving: bool, delta: float, responsibility_side: int = 0,
		team_serving: bool = false) -> PlayerInput:
	if not serving:
		_serve_plan = Vector3.INF
		_serving_master = false
	if level == 0 or not _local_roster(me):
		var stock := super(me, allies, opponents, ball, touch_count, rally_live, serving, delta, responsibility_side, team_serving)
		if _jump_charging: _cancel_jump(stock)
		if _jump_stage in [JumpSet.HOLD, JumpSet.GROUND]: stock.set_released = true
		_jump_stage = JumpSet.IDLE
		_jump_pass = -1
		_apply_call(stock, me, touch_count)
		_preview(stock, me, ball, touch_count)
		_cover_pin(stock, me, ball, touch_count)
		if _fast_pass >= 0:
			stock.set_released = true
			_fast_pass = -1
		return stock
	var base := difficulty_level
	var interval := think_mult
	var aim := aim_error_mult
	var dive := _dive_aim_err
	var run := power_run_chance
	var reaction := _block_react
	_boost = level
	difficulty_level = 2
	think_mult = interval * THINK[level] / BASE_THINK[base]
	aim_error_mult = aim * AIM[level] / BASE_AIM[base]
	_dive_aim_err = dive * DIVE[level] / BASE_DIVE[base]
	_specialize(me, touch_count, serving)
	var result: PlayerInput
	if serving and _boost == 3:
		result = _master_serve(me, allies, opponents, ball, touch_count, rally_live, delta, responsibility_side, team_serving)
	else:
		result = super(me, allies, opponents, ball, touch_count, rally_live, serving, delta, responsibility_side, team_serving)
	_apply_call(result, me, touch_count)
	if _boost >= 2 and me == fixed_setter:
		_tempo(result, me, ball, touch_count, delta)
		if _boost == 3 and (touch_count == 1 or _jump_charging):
			_jump_set(result, me, ball, touch_count)
	_preview(result, me, ball, touch_count)
	if _jump_pass >= 0: _jump_contact(result, me, ball, touch_count)
	if _boost == 3: _approach_input(result, me, ball, touch_count)
	_cover_pin(result, me, ball, touch_count)
	difficulty_level = base
	think_mult = interval
	aim_error_mult = aim
	_dive_aim_err = dive
	power_run_chance = run
	_block_react = reaction
	_boost = 0
	return result

func _covers_pin(me: Player, ball: Ball, touches: int) -> bool:
	return touches == 2 and plan != null and plan.pin_set >= 0 and plan.pin_set == ball.strike_seq \
		and me == plan.middle and _live(me)

# A native quick jump can stay charged after the set goes wide. Cancel it
# even between decisions, but only for our covering middle on this flight.
func _cover_pin(input: PlayerInput, me: Player, ball: Ball, touches: int) -> void:
	if not _covers_pin(me, ball, touches): return
	_quick_armed = false
	_attacking = false
	if me.grounded(): _cancel_jump(input)
	input.contact_pressed = false
	input.contact_released = false

# On Master, plan the last steps of high sets and charge before reaching
# the ball. Native timing is retained for short sets and other roles.
enum Approach { STAND, STEP, SPRINT }
var approach_seq := -1
var approach := Approach.STAND
var approach_started := false
var _approach_pin := Vector3.ZERO
var _run_start := Vector3.ZERO

func _wing(me: Player) -> bool:
	return me == plan.opposite or plan.roles[me].begins_with("OH")

func _want_power_run(me: Player, ball: Ball, allies: Array, opponents: Array, touch_count: int, side: float) -> bool:
	if _boost == 3 and touch_count == 2 and _wing(me): return false
	return super(me, ball, allies, opponents, touch_count, side)

func _clear_run(me: Player, from: Vector3, to: Vector3) -> bool:
	for q: Player in plan.players:
		if q == me or q.vacant or q.sitting: continue
		var near := Geometry2D.get_closest_point_to_segment(Vector2(q.global_position.x,q.global_position.z),
				Vector2(from.x,from.z), Vector2(to.x,to.z))
		if near.distance_to(Vector2(q.global_position.x,q.global_position.z)) < 0.92: return false
	return true

func _choose_run(me: Player, b: Ball, eta: float) -> void:
	approach_seq = b.strike_seq
	approach = Approach.STAND
	approach_started = false
	var r = match_node._rally
	if not is_finite(eta) or eta < 1.05 or eta > 2.0 or r.last_toucher != fixed_setter: return
	var rear: bool = not plan.front(me)
	if plan.runner and plan.runner != me: return
	if rear and (plan.back_target != me or me.in_front_zone()): return
	var side := me.team_side
	var pin := b.global_position + b.vel * eta
	pin.y = 0.0
	pin.z += side * 0.15
	var depth := pin.z * side
	if absf(pin.x - _cx) > _half_w - 0.20 or depth < 1.35: return
	if rear and depth < _half_l / 3.0 + 0.5: return
	if not rear and (depth > 3.15 or absf(pin.x - _cx) < 0.45 * _half_w): return
	var here := me.global_position
	if absf(here.x - pin.x) > 2.5 or (here.z - pin.z) * side < 0.65: return
	_approach_pin = pin
	# At 60 Hz a full sprint needs ~24 ground ticks plus 22-24 in
	# the air. A short approach needs 8 ground ticks and less carry.
	for style in [Approach.SPRINT, Approach.STEP]:
		var fast: bool = style == Approach.SPRINT
		var start := pin + Vector3(0,0,side * (5.95 if fast else 1.95))
		if fast and (me.stamina_locked or start.z * side > _half_l - 0.3): continue
		var budget := eta - (0.91 if fast else 0.62)
		if plan.gap(here, start) > 0.25 + 5.5 * budget or not _clear_run(me, start, pin): continue
		_run_start = start
		approach = style
		if not rear:
			plan.runner = me
			plan.run_seq = b.strike_seq
			plan.run_x = pin.x
		return

func _approach_input(input: PlayerInput, me: Player, b: Ball, touches: int) -> void:
	if touches != 2 or not _attacking or not _wing(me) or not _live(me):
		approach_seq = -1
		approach_started = false
		return
	var r = match_node._rally
	if r.touch_side != me.team_side or r.last_touch_kind != 2 or not plan.mobile(me): return
	var eta := _time_to_height(b, SET_READ_HEIGHT)
	if not me.grounded():
		# Charge during the flight. Waiting until the stock bot is near the
		# set leaves only enough time for a tip on a running jump.
		if approach_seq == b.strike_seq and approach_started and me.velocity.y > 0 and eta > 0.15:
			input.contact_pressed = true
		return
	if approach_seq != b.strike_seq: _choose_run(me, b, eta)
	if approach == Approach.STAND: return
	var fast := approach == Approach.SPRINT
	var until_jump := eta - 0.38
	var here := me.global_position
	# The stock timer waits for the hitter to reach the set. On a run the
	# hitter is still several steps behind it when the jump charge must start.
	input.jump_held = until_jump <= 0.75
	input.jump_released = until_jump <= 0.0
	input.jump_cancelled = false
	if not approach_started and until_jump <= (0.42 if fast else 0.15):
		var gap: float = plan.gap(here, _approach_pin)
		if fast and (gap < 5.15 or gap > 6.65 or me.stamina_locked or not _clear_run(me, here, _approach_pin)):
			if plan.attack_event.is_valid():
				plan.attack_event.call("approach fallback side=%d role=%s gap10=%d locked=%s" % [
					me.team_side,plan.roles[me],roundi(gap * 10.0),me.stamina_locked])
			approach = Approach.STEP
			fast = false
			_run_start = _approach_pin + Vector3(0,0,me.team_side * 1.95)
		# If the runway closes, move in immediately instead of waiting
		# for the last two steps at the old sprint mark.
		if fast or until_jump <= clampf(0.15 + (gap - 2.0) / 5.9, 0.15, 0.43):
			approach_started = true
			if plan.attack_event.is_valid():
				plan.attack_event.call("approach start side=%d role=%s sprint=%s gap10=%d" % [
					me.team_side,plan.roles[me],fast,roundi(gap * 10.0)])
	var target := _approach_pin if approach_started else _run_start
	var d := Vector2(target.x - here.x, target.z - here.z)
	if not approach_started:
		d -= Vector2(me.velocity.x,me.velocity.z) * 0.12
	input.sprint_held = fast and approach_started
	input.move = d.normalized() if d.length() > 0.20 else Vector2.ZERO

# Only bias the native service roll during this CPU's own serve. Restore
# personality fields immediately, including when F7 later disables tactics.
func _master_serve(me: Player, allies: Array, opponents: Array, ball: Ball, touches: int,
		live: bool, delta: float, responsibility: int, team_serving: bool) -> PlayerInput:
	if not _serving_master:
		_serving_master = true
		_float_choice = plan.choose_float(float_server_trait)
	var jump_chance := serve_jump_chance
	var run_chance := serve_run_chance
	var float_chance := serve_float_chance
	var jump_trait := jump_server_trait
	var float_trait := float_server_trait
	var forced := jump_server_forced
	serve_jump_chance = 1.0
	serve_run_chance = 1.0
	serve_float_chance = 1.0 if _float_choice else 0.0
	jump_server_trait = true
	float_server_trait = _float_choice
	jump_server_forced = not _float_choice
	var input := super.think(me, allies, opponents, ball, touches, live, true, delta, responsibility, team_serving)
	serve_jump_chance = jump_chance
	serve_run_chance = run_chance
	serve_float_chance = float_chance
	jump_server_trait = jump_trait
	float_server_trait = float_trait
	jump_server_forced = forced
	# Start the swing at the last step, not at the start of the run. Charging
	# too early slows the approach and leaves the toss beyond hitting range.
	if _serving and _serve_jump and _serve_run and not input.contact_released:
		var final_step := me.grounded() and input.jump_held and absf(me.global_position.z) < _half_l + 0.84
		if final_step or (not me.grounded() and me.velocity.y > 0.0):
			input.contact_pressed = true
	return input

# Start only when the native setter has committed to a second contact.
# Check both the standing meeting point and the higher interception.
func _jump_set(input: PlayerInput, me: Player, b: Ball, touches: int) -> void:
	if not input.set_pressed and not _jump_charging: return
	var r = match_node._rally
	var left := _remaining(b)
	var ready: bool = touches == 1 and _live(me) and r.serve_received and plan.setter_has_ball(r) \
			and _mode == MODE_RECEIVE and not _attacking and not b.tip_drop and not b.float_serve \
			and me.grounded() and plan.mobile(me) and not me.stamina_locked \
			and me.stamina > STAMINA_RESERVE and b.vel.y < 0.0
	if not ready or (_jump_charging and _jump_pass != b.strike_seq):
		if _jump_charging: _cancel_jump(input)
		return
	if not _jump_charging and (left < 0.345 or left > 0.46 or _jump_pass == b.strike_seq \
			or me.contact_state != 0 or input.contact_pressed or input.contact_released): return
	var eta := _time_to_height(b, 2.80)
	var aim := b.global_position + b.vel * eta
	var drift := me.global_position + me.velocity * minf(eta, 0.14)
	# Quick sets are already charging. On a low pass, only start the
	# shorter high-set press in the air if already under the ball.
	var reach := 0.55 if _fast_pass != b.strike_seq and left - eta > 0.16 else 0.78
	if not is_finite(eta) or eta < 0.08 or (not _jump_charging and left - eta > 0.174) \
			or aim.z * me.team_side < 1.0 or aim.z * me.team_side > 4.2 \
			or absf(aim.x - _cx) > _half_w * 0.78 or plan.gap(aim, drift) > reach \
			or plan.gap(me.global_position, plan._meeting) > 1.05:
		if _jump_charging: _cancel_jump(input)
		return
	_jump_pass = b.strike_seq
	_jump_charging = left > 0.275
	input.jump_held = _jump_charging
	input.jump_released = not _jump_charging

func _cancel_jump(input: PlayerInput) -> void:
	_jump_charging = false
	input.jump_cancelled = true
	input.jump_released = false
	input.jump_held = false

# Auto-release waits for standing height, too late for an airborne setter.
# Keep the early native call/preview, then time a short manual press for
# a high set. Quick sets already have their own manual release in _tempo.
func _jump_contact(input: PlayerInput, me: Player, b: Ball, touches: int) -> void:
	if touches != 1 or not _live(me) or _jump_pass != b.strike_seq:
		if _jump_stage in [JumpSet.HOLD, JumpSet.GROUND]: input.set_released = true
		_jump_stage = JumpSet.IDLE
		_jump_pass = -1
		return
	# A native receive/attack decision can issue a swing on the takeoff
	# frame. Only the committed set can own the buttons during this jump.
	if _jump_charging or _jump_stage != JumpSet.IDLE or _fast_pass == b.strike_seq:
		input.contact_pressed = false
		input.contact_released = false
	if _jump_charging and _jump_stage == JumpSet.IDLE and _fast_pass < 0:
		_jump_stage = JumpSet.WAIT
	if _jump_stage == JumpSet.IDLE: return
	# If the ball drifts out of range or takeoff fails, return to the normal
	# one-tick tap. A long standing charge would undershoot a wing attacker.
	if _jump_stage == JumpSet.GROUND:
		input.set_auto = true
		input.set_released = true
		_jump_stage = JumpSet.IDLE
		return
	if _jump_stage == JumpSet.WAIT and (input.jump_cancelled or (me.grounded() and _remaining(b) < 0.22)):
		input.set_auto = true
		input.set_pressed = true
		input.set_released = false
		_jump_stage = JumpSet.GROUND
		return
	# Arm the set once, on takeoff. Leaving a gap for an airborne attack
	# or accepting a repeated native press can turn a high set into a spike.
	input.set_auto = false
	input.set_pressed = false
	input.set_released = false
	if _jump_stage == JumpSet.WAIT and input.jump_released:
		input.set_pressed = true
		_jump_stage = JumpSet.HOLD
	elif _jump_stage == JumpSet.HOLD and b.global_position.y - me.global_position.y <= 1.78:
		input.set_released = true
		_jump_stage = JumpSet.IDLE

func _preview(input: PlayerInput, me: Player, ball: Ball, touches: int) -> void:
	if touches != 1 or not input.set_pressed or not _live(me) or not plan.announce.is_valid(): return
	if _hitter_strike != ball.strike_seq and plan._called_by != me: return
	plan.preview_set(match_node._rally, me, _hitter, _fast_pass == ball.strike_seq, _half_w, _cx)

# A call can arrive after the bot picked its first target. Commit at the
# set button and keep the same lane through release, even on stock difficulty.
func _apply_call(input: PlayerInput, me: Player, touches: int) -> void:
	if touches != 1 or not _live(me): return
	var r = match_node._rally
	if input.set_pressed:
		var chosen := _hitter if _hitter_strike == r.ball.strike_seq else null
		plan.start_set(r, me, _half_w, _cx, chosen, _boost)
	if plan.back_by == me and plan.back_pass == r.ball.strike_seq and plan.same_pass(r):
		_hitter = plan.back_target
		_hitter_strike = plan.back_pass
		_second_ball_roll = false
		input.aim = plan.back_point
		return
	if plan._called_by != me or not plan.same_pass(r): return
	_hitter = plan.caller
	_second_ball_roll = false
	input.aim = plan.call_target(_half_w, _cx)

# Charge using the normal set button. A tap gives a tower even if the native
# bot labelled the play quick. Never lower the ball for a human or a late MB.
func _tempo(input: PlayerInput, me: Player, b: Ball, touches: int, delta: float) -> void:
	if _fast_pass >= 0:
		var same := touches == 1 and _live(me) and b.strike_seq == _fast_pass
		_fast_time -= delta
		input.set_auto = false
		# The timer controls the minimum charge, not whether the ball is
		# within reach. A crossing pass can still be well above the hands.
		var high := same and _jump_pass == b.strike_seq and not me.grounded() \
				and b.global_position.y - me.global_position.y > 1.78
		input.set_released = not same or (_fast_time <= 0.0 and not high)
		if same: input.aim = _fast_aim
		if input.set_released: _fast_pass = -1
		return
	if _jump_stage != JumpSet.IDLE: return
	if not input.set_pressed or touches != 1 or not _live(me) or _hitter != plan.middle or not _hitter.is_bot: return
	if not plan.setter_has_ball(match_node._rally) or not plan.quick_ready(_half_w, _cx): return
	if _remaining(b) < 0.30: return
	var aim := input.aim
	aim.x = move_toward(plan.middle.global_position.x, aim.x, 0.85)
	aim.z = me.team_side * 1.85
	if plan.gap(aim, plan.middle.global_position) > 2.4 or plan.gap(aim, me.global_position) > 4.1: return
	_fast_pass = b.strike_seq
	# At 60 Hz, 12 held frames still give the high arc. Allow 13 or 14
	# ticks for a quick, with at least four frames to spare before contact.
	_fast_time = 0.21 if _boost == 2 else 0.225
	_fast_aim = aim
	input.aim = aim
	input.set_auto = false

# Use the role from the lineup, even when the side changes or a player rotates.
# These affect decisions only. Movement, charge limits and contact stay native.
func _specialize(me: Player, touches: int, serving: bool) -> void:
	if serving: return
	var gain: float = SPECIALTY[_boost]
	match plan.roles[me]:
		"OH1", "OH2":
			_dive_aim_err *= 1.0 - 0.25 * gain
			if touches == 0: aim_error_mult *= 1.0 - 0.28 * gain
			if touches == 2: power_run_chance = lerpf(power_run_chance, 1.0, 0.34 * gain)
		"MB1", "MB2":
			if plan.front(me):
				_block_react *= 1.0 - 0.30 * gain
				if touches == 0: think_mult *= 1.0 - 0.15 * gain
		"OP":
			if touches == 2:
				power_run_chance = lerpf(power_run_chance, 1.0, 0.82 * gain)
				aim_error_mult *= 1.0 - 0.23 * gain
			elif touches == 1 and match_node._rally.last_toucher == fixed_setter:
				think_mult *= 1.0 - 0.18 * gain
		"S":
			if touches == 1:
				think_mult *= 1.0 - 0.25 * gain
				aim_error_mult *= 1.0 - 0.36 * gain

func _block(input: PlayerInput, me: Player, allies: Array, ball: Ball, delta: float) -> void:
	if not _boost:
		super(input, me, allies, ball, delta)
		return
	var timing := _block_timing_err
	_block_timing_err *= BLOCK_ERROR[_boost]
	super(input, me, allies, ball, delta)
	_block_timing_err = timing

func _local_roster(me: Player) -> bool:
	if not enabled or not is_instance_valid(match_node) or not is_instance_valid(net_node):
		return false
	if match_node._net_role != 0 or net_node.in_match or not is_instance_valid(me) or me != member:
		return false
	var r = match_node._rally
	if r == null or r.practice or r.team_size != 6 or r.players.size() != 12:
		return false
	var p := fixed_setter
	if not is_instance_valid(p) or p.team_side != me.team_side or p.vacant or p.sitting:
		return false
	return plan != null and plan.roles.has(me) and plan.setter == p and (p.is_bot or p == plan.chosen_player)

func _live(me: Player) -> bool:
	if not _local_roster(me) or match_node._phase != 4: return false
	var r = match_node._rally
	return r.live and r.serve_done

func _available(me: Player) -> bool:
	return _live(me) and plan.mobile(fixed_setter)

func _target_point(side: float) -> Vector3:
	# Halfway between the middle and right front attackers, slightly off the net.
	return Vector3(_cx + side * _half_w * 0.17, 0.0, side * 2.15)

func _serve_formation_spot(side: float, allies: Array = []) -> Vector3:
	var native := super(side, allies)
	if not _local_roster(member) or match_node._phase not in [3, 4]: return native
	var r = match_node._rally
	if r.serve_done or r.serve_side != -member.team_side or _serving: return native
	if not plan.zones.has(member) or side != member.team_side: return native
	return plan.formation(member, _half_w, _half_l, _cx)

var _covered := false
var _incoming := Vector3.ZERO
var _yielding := false
var _hitter: Player
var _hitter_strike := -1
var _close_hitter: Player
var _close_seq := -1
var _shape := 0 # 0 native, 1 transition to attack, 2 defensive base, 3 attack cover

func _approach_target(side: float) -> Vector3:
	return plan.approach(_target_point(side), _incoming, _half_w, _cx)

func _decide(me: Player, allies: Array, opponents: Array, b: Ball, touch_count: int, responsibility_side: int) -> void:
	decisions += 1
	_covered = false
	_yielding = false
	_shape = 0
	super(me, allies, opponents, b, touch_count, responsibility_side)
	if _covers_pin(me, b, touch_count) and plan.mobile(me) and me.grounded():
		# Cover the inside rebound instead of returning to rotation slot 4.
		_mode = MODE_DEFEND
		_shape = 3
		_move_target = Vector3(plan.pin_point.x + me.team_side * 2.9, 0, me.team_side * 2.9)
		if plan.gap(me.global_position, _move_target) > 0.65: _parked = false
		return
	if touch_count == 0 and me == fixed_setter and b.tip_drop and _live(me) and not _serving and not _attacking:
		var point: Vector3 = plan.right_tip(match_node._rally, _half_w, _cx)
		if point.is_finite():
			_mode = MODE_RECEIVE
			_move_target = point
			_covered = false
			_parked = false
			return
	if not _live(me) or _serving or _attacking or _mode == MODE_RECEIVE: return
	var r = match_node._rally
	var side: int = me.team_side
	if me == plan.middle and r.touch_side == -side and r.touch_count == 2 and r.serve_received:
		if _close_block(me, allies, opponents, b, side): return
	if _mode not in [MODE_IDLE, MODE_DEFEND, MODE_SUPPORT]: return
	if _mode != MODE_IDLE and touch_count == 0 and me == fixed_setter and _covered and plan.mobile(me):
		_mode = MODE_SUPPORT
		_move_target = _approach_target(side)
		_parked = false
		return
	if me.getting_up() or me.diving() or me.knocked() or me.sitting: return
	# A spike and a block both look like zero local touches. On a rebound
	# the rally can be neutral (0, 0) until the next dig. Stay in role
	# instead of chasing the opposite service slot. The selected receiver,
	# a live blocker and a setter released on a real pass have priority.
	if touch_count == 0 and r.serve_received and not plan.front(me):
		_home(me, _read_side(b, side) if r.touch_side == -side and r.touch_count == 2 else 0.0)
		return
	# After S digs, OP owns the second ball. Keep both passive wings in
	# their defensive lanes until cover takes over on the second contact.
	if touch_count == 1 and _mode == MODE_DEFEND and not plan.front(me) and r.touch_side == side \
			and plan.first_contact(r) == fixed_setter and plan.organizer(r) == plan.opposite:
		_home(me, 0.0)
		return
	if touch_count == 1 and me != fixed_setter:
		var setup: Player = plan.organizer(r)
		if setup == fixed_setter:
			if plan.front(me): _open_for_set(me)
			else:
				_home(me, 0.0)
				# Start an approach behind the line on a playable pass.
				var lane: int = plan.rear_lane(me)
				if lane and _boost >= 2 and not me.in_front_zone():
					var spot: Vector3 = plan.rear_point(lane,_half_w,_cx)
					spot.z += side * 1.85
					if plan.gap(me.global_position,spot) < 5.8:
						_move_target = spot
						if plan.gap(me.global_position,spot) > 0.65: _parked = false
			return
		if setup != null and me != setup and plan.front(me) and (me == plan.outside or me == plan.opposite):
			_open_for_set(me)
			return
	if _mode != MODE_IDLE and touch_count == 0 and _covered and me != fixed_setter and plan.front(me) and plan.bases[me] != 3:
		# Release an unclaimed pin hitter only on a covered incoming ball.
		if _incoming.z * side > 0.2 and plan.gap(me.global_position, _incoming) > 2.1:
			_open_for_set(me)
		return
	# On an OP relief set the middle's original rotation slot can be 4.
	# Cover inside a ready OH, leaving the approach open.
	if me == plan.middle and r.serve_received and r.touch_side == side and r.touch_count == 2 \
			and r.last_touch_kind == 2 and r.last_toucher == plan.opposite:
		var oh: Player = plan.outside
		var eta := _time_to_height(b, SET_READ_HEIGHT)
		if oh.is_bot and plan.mobile(oh) and is_finite(eta) and eta > 0.0:
			var pin := b.global_position + b.vel * eta
			if pin.z * side > 0.2 and (pin.x - _cx) * side < -0.45 * _half_w \
					and plan.gap(oh.global_position, pin) < 2.85:
				_shape = 3
				_move_target = Vector3(pin.x + side * 2.95, 0.0, side * 2.8)
				if plan.gap(me.global_position, _move_target) > 0.7: _parked = false
				return
	# The native receiver and close support already cover the set. Without this
	# the other defenders sprint back to service order, then have to switch twice.
	if r.serve_received and r.touch_side == side and r.touch_count == 2 \
			and _mode == MODE_DEFEND and not plan.front(me):
		_home(me, _read_side(b, side), true)
		return
	# Never interrupt a serve, receive, jump, block, dig or attack.
	var waiting: bool = not r.serve_received and r.serve_side == side
	var opponent_has_ball: bool = r.touch_side == -side and r.touch_count in [1, 2] and r.serve_received
	var sent: bool = r.touch_side == side and r.touch_count == 3
	if waiting or opponent_has_ball or sent:
		var threat := 0.0
		if opponent_has_ball and r.touch_count == 2:
			threat = _read_side(b, side)
		_home(me, threat)

func _read_side(b: Ball, side: int) -> float:
	return clampf((b.global_position.x + b.vel.x * 0.23 - _cx) * side / (_half_w * 0.67), -1.0, 1.0)

func _home(me: Player, threat: float, attack := false) -> void:
	_shape = 3 if attack else 2
	_move_target = plan.cover_attack(me, _half_w, _half_l, _cx, threat) if attack \
		else plan.defense(me, _half_w, _half_l, _cx, threat)
	if not plan.front(me):
		if attack and plan.runner and plan.runner != me and absf(_move_target.x - plan.run_x) < 1.8:
			_move_target.x = plan.run_x - signf(plan.run_x - _cx) * 1.8
		_move_target = plan.back_spacing(me, _move_target, _half_w, _half_l, _cx, threat, attack)
	if plan.gap(me.global_position, _move_target) > 0.7: _parked = false

func _open_for_set(me: Player) -> void:
	_shape = 1
	# An early quick jump finishes before a full-width set reaches the pin.
	# Clear the anticipation only. The stock attack still handles the jump.
	if _quick_armed and plan.wide_outlet(me, _half_w, _cx):
		_quick_armed = false
	_move_target = plan.approach_lane(me, _half_w, _half_l, _cx)
	if _boost == 3 and _wing(me) and plan.setter_has_ball(match_node._rally) and not plan.front(fixed_setter) \
			and plan.first_contact(match_node._rally) != me and absf(_move_target.x - _cx) > _half_w * 0.6:
		_move_target.z = me.team_side * maxf(absf(_move_target.z), minf(4.82, _half_l * 0.36))
	if plan.bases[me] == 3 and plan.setter_has_ball(match_node._rally):
		_move_target = plan.clear_lane(me, _move_target, _half_w, _half_l, _cx)
		_yielding = plan.outlets.has(me)
	if plan.gap(me.global_position, _move_target) > 0.5: _parked = false

func _pick_receiver(me: Player, allies: Array, landing: Vector3, eta: float, touch_count: int) -> Player:
	var normal := super(me, allies, landing, eta, touch_count)
	if touch_count == 2 and plan != null and plan.pin_set >= 0 and _live(me) \
			and plan.pin_set == match_node._rally.ball.strike_seq and allies.has(plan.outside) and (not normal or normal.is_bot):
		return plan.outside
	if touch_count == 2 and _boost == 3 and plan.runner and _live(me) and (not normal or normal.is_bot):
		var pin: Player = plan.runner
		if plan.run_seq == match_node._rally.ball.strike_seq and plan.mobile(pin) and (me == pin or allies.has(pin)):
			return pin
	if touch_count == 2 and _live(me) and plan.back_target != null:
		var runner: Player = plan.rear_receiver(match_node._rally, landing, eta)
		if runner and (not normal or normal.is_bot or normal == runner): return runner
		return normal
	if touch_count == 0:
		if not _live(me): return normal
		var r = match_node._rally
		if r.ball.tip_drop and (not normal or normal.is_bot) and plan.right_tip(r, _half_w, _cx).is_finite():
			return fixed_setter
		var chosen: Player = plan.reception(r, normal, landing, eta, self)
		# A projected reception can still hit the block or be spiked.
		# Release S only after the ball clears the net. Keep serve reads early.
		if r.serve_received and r.ball.global_position.z * me.team_side < 0.65: return chosen
		if chosen != me and chosen != fixed_setter and landing.z * me.team_side > 0.2:
			_covered = plan.covers(chosen, landing, eta)
			_incoming = landing
		return chosen
	# The game passes the other five players only. S must vote for itself too.
	if touch_count != 1 or not _live(me) or (me != fixed_setter and not allies.has(fixed_setter)):
		return normal
	var r = match_node._rally
	var pick := _second_ball(me, normal, landing, eta)
	if pick == me and plan.caller != null and plan.organizer(r) == me \
			and plan.called_hitter(r, me, eta, _half_w, _cx) != null:
		_second_ball_roll = false
	return pick

func _second_ball(me: Player, normal: Player, landing: Vector3, eta: float) -> Player:
	var r = match_node._rally
	if r.touch_side != me.team_side or r.touch_count != 1: return normal
	if plan.first_contact(r) == fixed_setter:
		var op_ready: bool = r.serve_received and _op_can_set(landing, eta)
		var pick: Player = plan.second(r, normal, landing, eta, false, op_ready)
		# A nearby OP covering for S should set for a teammate. Suppress only
		# a second-ball dump on this play, keeping normal third-ball attacks.
		if op_ready and pick == me and me == plan.opposite:
			_second_ball_roll = false
		return pick
	# Human setters keep manual input. Yield only on a reachable pass and
	# release to the native receiver if S stays deep or the pass runs away.
	if not fixed_setter.is_bot:
		var human_ready: bool = plan.covers(fixed_setter, landing, eta)
		return plan.second(r, normal, landing, eta, human_ready)
	var distance: float = plan.gap(fixed_setter.global_position, landing)
	var committed: bool = plan.setter_has_ball(r)
	var reach := 1.15 + maxf(eta, 0.0) * 7.8
	var reachable: bool = plan.mobile(fixed_setter) and (distance <= 1.25 or \
		(eta > 0.09 and distance <= reach and (\
		_can_get_there(fixed_setter, distance, eta) or (committed and distance < 1.0 + eta * 6.0))))
	return plan.second(r, normal, landing, eta, reachable)

# Prefer a nearby opposite only after S takes touch one. Distance is measured
# against the predicted playable point, never the current position of the ball.
func _op_can_set(landing: Vector3, eta: float) -> bool:
	var op: Player = plan.opposite
	if not plan.mobile(op) or not landing.is_finite() or not is_finite(eta): return false
	if not op.is_bot and op != plan.chosen_player: return false
	var d: float = plan.gap(op.global_position, landing)
	if d <= 1.05: return true
	var held: bool = plan.owner == op and plan.same_pass(match_node._rally)
	var radius := 3.45 if held else 3.0
	if d > radius or (not held and eta < 0.25) or not plan.covers(op, landing, eta): return false
	if not op.is_bot: return true
	return _can_get_there(op, d, eta) or (held and d <= 0.85 + eta * 5.6)

func _pick_support(me: Player, allies: Array, receiver: Player, touch_count: int = 0) -> Player:
	var normal := super(me, allies, receiver, touch_count)
	if touch_count == 0 and _available(me) and receiver != null and receiver != fixed_setter \
			and (me == fixed_setter or allies.has(fixed_setter)) and (me != fixed_setter or _covered):
		return fixed_setter
	return normal

func _support_spot(me: Player, ball: Ball, touch_count: int, side: float) -> Vector3:
	var normal := super(me, ball, touch_count, side)
	if touch_count == 0 and me == fixed_setter and _covered and _available(me):
		return _approach_target(side)
	return normal

func _remaining(ball: Ball) -> float:
	var t := _time_to_height(ball, 1.65)
	return clampf(t, 0.0, 1.85) if is_finite(t) else 0.0

func _pick_attacker(me: Player, allies: Array) -> Player:
	var normal := super(me, allies)
	if not _live(me) or plan.owner != me: return normal
	var r = match_node._rally
	_hitter = plan.hitter(r, me, normal, _remaining(r.ball), _half_w, _cx, _boost)
	_hitter_strike = r.ball.strike_seq
	return _hitter

func _touch_aim(me: Player, allies: Array, opponents: Array, b: Ball, touch_count: int, side: float) -> Vector3:
	_hitter = null
	var normal := super(me, allies, opponents, b, touch_count, side)
	if _boost and _serving and not _serve_out and normal.z * side < 0.0:
		if not _serve_plan.is_finite():
			_serve_plan = _serve_gap(normal, opponents, side)
			_last_serve = _serve_plan
		return _safe_serve_target(_serve_plan, side)
	if _boost and touch_count == 2 and not _serving and not _attack_out_roll and _live(me) \
			and normal.z * side < 0 and match_node._rally.touch_side == me.team_side:
		return _attack_lane(normal, opponents, b, side)
	if touch_count == 1 and _hitter and not _serving and _live(me) and plan.organizer(match_node._rally) == me:
		return plan.set_target(_hitter, normal, _remaining(b), _half_w, _cx)
	if touch_count != 0 or me == fixed_setter or _serving or not _available(me):
		return normal
	if normal.z * side < 0.1 or not allies.has(fixed_setter):
		return normal
	# Keep some native pass variation and lead the setter towards the net.
	var lead := _target_point(side)
	var pos := fixed_setter.global_position
	lead.x += clampf((pos.x - lead.x) * 0.30, -1.3, 1.3)
	lead.z += side * clampf((pos.z * side - 2.15) * 0.27, 0.0, 2.0)
	lead.y = normal.y
	return lead.lerp(normal, 0.14)

# Elite can drop short. Master aims for deep seams on a full approach.
# Keep the engine's safety clamp and its deliberate service misses.
func _serve_gap(native: Vector3, opponents: Array, side: float) -> Vector3:
	var best := native
	var score := -INF
	var depths := [0.75] if _boost == 1 else [0.42, 0.82]
	if _boost == 3: depths = [0.79, 0.90] if _float_choice else [0.84, 0.91]
	for lane in [-0.78, -0.38, 0.0, 0.38, 0.78]:
		for depth in depths:
			var spot := Vector3(_cx + lane * _half_w, native.y, -side * depth * _half_l)
			var gap := INF
			for p: Player in opponents:
				if not is_instance_valid(p) or p.vacant or p.sitting: continue
				var pos := p.global_position
				if _boost == 3: pos += p.velocity.limit_length(6.0) * 0.2
				gap = minf(gap, plan.gap(spot, pos))
			if not is_finite(gap): continue
			var value: float = gap - 0.055 * plan.gap(spot, native)
			if _last_serve.is_finite() and plan.gap(spot, _last_serve) < 2.6: value -= 1.15
			if value > score:
				score = value
				best = spot
	return native.lerp(best, [0.0, 0.46, 0.78, 0.94][_boost])

# Compare a few legal targets against the current block and back court. Keep
# the original trajectory for difficult low sets or deliberate native errors.
func _attack_lane(native: Vector3, opponents: Array, b: Ball, side: float) -> Vector3:
	var eta := _time_to_height(b, SET_READ_HEIGHT)
	if b.vel.y <= 0 and b.global_position.y >= 3.3 and b.global_position.y <= SET_READ_HEIGHT: eta = 0.0
	if not is_finite(eta) or eta < 0.0 or eta > 0.65: return native
	var hit := b.global_position + b.vel * eta
	var depth := hit.z * side
	if depth < 0.45 or depth > _half_l * 0.30: return native
	var best := native
	var score := _space(hit, native, opponents, side) + (3 - _boost) * 0.42
	var width := _half_w * (0.78 + 0.045 * _boost)
	var short := maxf(_half_l * 0.36, depth * 2.65)
	var lanes := [-width, 0.0, width] if _boost == 1 else [-width, -0.45 * width, 0.0, 0.45 * width, width]
	var depths := [short, _half_l * 0.88]
	for x in lanes:
		for z in depths:
			var option := Vector3(_cx + x, native.y, -side * z)
			# Retain some of the native aim, especially at lower levels.
			option = option.lerp(native, 0.26 - 0.075 * _boost)
			var value := _space(hit, option, opponents, side)
			if value > score:
				best = option
				score = value
	return best

func _space(hit: Vector3, target: Vector3, opponents: Array, side: float) -> float:
	var travel := absf(hit.z - target.z)
	var opening := 1.7
	var floor_space := 5.0
	for p: Player in opponents:
		if not is_instance_valid(p) or p.vacant or p.sitting or p.knocked(): continue
		var pos := p.global_position
		if _boost == 3:
			var lead := 0.075 if absf(pos.z) <= 1.65 else 0.22
			pos += p.velocity.limit_length(6.0) * lead
		if absf(pos.z) <= 1.65 and not p.diving():
			var crossing := lerpf(hit.x, target.x, (hit.z * side + 0.35) / travel)
			opening = minf(opening, absf(pos.x - crossing))
		else:
			floor_space = minf(floor_space, plan.gap(target, pos))
	return opening * 2.8 + floor_space * 0.55

# On the way down from a block, OP can lock the stock quick set even while
# a high dig is still rising across the court. Let the game track the pass
# until the outlet opens. Leave low balls and any started release alone.
func _dedicated_set(input: PlayerInput, me: Player, allies: Array, b: Ball, touch_count: int, delta: float) -> bool:
	if touch_count == 1 and not _set_holding and b.vel.y > 0.0 and _live(me) and me == plan.opposite:
		var r = match_node._rally
		if r.serve_received and plan.first_contact(r) == fixed_setter and plan.gap(me.global_position, b.global_position) > 2.7 \
				and _remaining(b) > 0.65:
			return false
	return super(input, me, allies, b, touch_count, delta)

# Read a high opposing set while there is still time to close. The stock
# team may count a human at the net as the middle and drop the actual MB.
func _close_block(me: Player, allies: Array, opponents: Array, b: Ball, side: int) -> bool:
	if not _front_row or not plan.mobile(me): return false
	# A reassignment on takeoff can leave a jumping MB without block input.
	# Keep the read only for this same set. Stock timing still runs the jump.
	if _block_went and b.strike_seq == _close_seq:
		if not is_instance_valid(_close_hitter) or _close_hitter.team_side != -side: return false
		_mode = MODE_BLOCK
		_threat = _close_hitter
		_move_target = Vector3(me.global_position.x, 0.0, BLOCK_STAND_OFF * side)
		return true
	if b.global_position.z * side >= 0.0 or me.global_position.y > 0.12: return false
	var t := _time_to_height(b, SET_READ_HEIGHT)
	if not is_finite(t) or t <= 0.0 or t > 1.5: return false
	var set_at := b.global_position + b.vel * t
	# Only horizontal coordinates matter for blocker and hitter reach.
	if set_at.z * side >= -0.22 or set_at.z * side < -3.4 or absf(set_at.x - _cx) > _half_w: return false
	var hitter: Player
	var best := 1.65 + minf(t * 3.1, 1.6)
	for p: Player in opponents:
		if p == match_node._rally.last_toucher or not plan.mobile(p): continue
		var cost: float = plan.gap(p.global_position, set_at)
		if p.global_position.y > 0.3: cost -= 0.45
		if cost < best:
			best = cost
			hitter = p
	if not hitter: return false
	var lane := _seam(set_at.x, me, allies, t)
	if not is_finite(lane): return false
	var dest := Vector3(lane, 0.0, BLOCK_STAND_OFF * side)
	if plan.gap(me.global_position, dest) > 1.15 + t * 5.7: return false
	_mode = MODE_BLOCK
	# The stock flag can remain true after landing, until the next read.
	# Adopt the new set for takeoff only once the native jump is rearmed.
	if not _block_went:
		_close_hitter = hitter
		_close_seq = b.strike_seq
	_threat = hitter
	_move_target = dest
	_parked = false
	return true

# Prefer the seam on a wide attack. If a teammate is already there,
# consider either shoulder, never the body itself or beyond the antenna.
func _seam(x: float, me: Player, allies: Array, eta := 0.0) -> float:
	var inside := clampf((x - _cx) / (_half_w * 0.34), -1.0, 1.0)
	var wide := absf(inside) == 1.0
	var desired: float = x - 0.8 * inside + 0.24 * _block_lane_err * BLOCK_ERROR[_boost]
	var width := BLOCK_SPACE_GAP + 0.08
	var choices: Array[float] = [desired]
	var occupied: Array[float] = []
	for p: Player in allies:
		if p.sitting or absf(p.global_position.z) > 1.5 or absf(p.global_position.x - x) > 3.2: continue
		var at := p.global_position.x
		# Follow a moving pin's inside shoulder instead of racing around it.
		# Only anticipate outward motion by a bot. A human owns the actual lane.
		if wide and p.is_bot and p.global_position.y < 0.12 and (at - me.global_position.x) * inside >= 0.0 \
				and p.velocity.x * inside > 0.4:
			var ahead := minf((x - at) * inside + 0.15, 1.0)
			at += inside * maxf(0.0, minf(ahead, eta * 3.0))
		occupied.append(at)
		choices.append(at - width)
		choices.append(at + width)
	var result := INF
	var best := INF
	for lane in choices:
		# Approach an occupied wing from inside while the set is high.
		# Do not extend the reach of a third blocker into a closed lane.
		var trailing := wide and occupied.size() == 1 and (x - lane) * inside > 0.0
		var span := 1.65 + minf(0.35, eta * 1.5) if trailing else 1.65
		if absf(lane - x) > span or absf(lane - _cx) > _half_w - 0.25: continue
		var cost := absf(lane - desired) + 0.22 * absf(lane - me.global_position.x)
		for at in occupied:
			if absf(lane - at) < BLOCK_SPACE_GAP:
				cost = INF
				break
			if wide and (at - me.global_position.x) * inside > 0.0 and (lane - at) * inside > 0.0:
				cost += 2.5
		if cost < best:
			best = cost
			result = lane
	return result
