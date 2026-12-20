extends RefCounted
# One plan shared by all CPU brains on ONE side. It never owns the match or a brain.
# 0..5 are the game's roster indices. The order below follows an actual side-out.
const RING := [0, 1, 2, 5, 4, 3]
const ZONES := [4, 3, 2, 5, 6, 1]
const ROLES := ["S", "MB1", "OH2", "OP", "MB2", "OH1"]
const PRIORITY := [1, 2, 0, 4, 5, 3]

var side: int
var chosen_player: Player
# Mix deliveries across the whole team, including a change of server. Keep
# the first hard drive and avoid long runs of a single type.
var _serve_count := 0
var _last_float := -3
var setter: Player
var opposite: Player
var players := []
var roles := {}
var zones := {}
var _roster := {}
var _rotation := -1

var owner: Player
var _strike := -1
var _passer: Player
var _released := false
var _lost_op := false
var _serve_id := -1
var _serve_frame := -1
var _receiver: Player
var _approach := Vector3.ZERO
var _meeting := Vector3.ZERO
var _eta := 0.0
var outlets := {}
# Home positions are distinct from service-order zones and follow each team
# across a change of ends. Only the CPU gets movement commands.
var bases := {}
var outside: Player
var middle: Player
var _back_human: Player
var _last_hitter: Player
var _choice: Player
var _choice_by: Player
var _behind := false
var _read_target: Player
var _read_from := Vector3.ZERO
var caller: Player
var _call_strike := -1
var _call_until := -1
var _set_started := -1
var _called_by: Player
var call_result := ""
var _declined := ""
const CALL_RANGE := 7.8
var announce: Callable
var back_enabled := true
var attack_event: Callable
# Keep the chosen hitter while they pull away from the net for a run.
var runner: Player
var run_seq := -1
var run_x := 0.0
# A human outside hitter can back up beyond the sideline before a high set.
# Keep this separate from caller (acknowledged at contact) and the HUD.
var _pin_by: Player
var _pin_pass := -1
var pin_set := -1
var pin_point := Vector3.ZERO
var back_target: Player
var back_by: Player
var back_lane := 0
var back_point := Vector3.ZERO
var back_pass := -1
var back_set := -1
var called_lane := 0
var _half_length := 0.0

# Report the selected hitter only once the CPU actually presses set. This
# observes the decision without re-running the AI or consuming random draws.
func preview_set(r, me: Player, target: Player, fast: bool, half_w: float, cx: float) -> void:
	if not announce.is_valid() or not me.is_bot or organizer(r) != me: return
	if not is_instance_valid(target) or not bases.has(target) or target == me: return
	if not front(target):
		if target == back_target and me == back_by and back_pass == r.ball.strike_seq:
			announce.call(me, target, back_lane, "rear")
		return
	var lane: int = bases[target]
	var kind := "high"
	if fast and target == middle:
		kind = "quick"
	elif me != setter or _meeting.z * side > 4.5:
		kind = "adjust"
	elif lane == 2 and left_pass(half_w, cx):
		kind = "back"
	announce.call(me, target, lane, kind)

func setup(r, team_side: int, local_player: Player = null, requested := "") -> bool:
	side = team_side
	players.resize(6)
	for p in r.players:
		if not is_instance_valid(p) or p.vacant: return false
		if p.team_side != side: continue
		var index: int = r.slots.get(p, -1)
		if index < 0 or index > 5 or players[index] != null: return false
		players[index] = p
		_roster[p] = index
	if _roster.size() != 6: return false
	# Shift the complete 5-1 ring, never the game's roster or serve slots.
	# Align to the local player's identity, including after a change of ends.
	if requested in ["OH1", "MB1", "OP", "S"] and _roster.has(local_player) and not local_player.is_bot:
		var slot_index := RING.find(_roster[local_player])
		var pivot: Player = players[RING[posmod(slot_index - ROLES.find(requested), 6)]]
		# Do not silently appoint a second local human as setter.
		if pivot.is_bot or pivot == local_player:
			chosen_player = local_player
			setter = pivot
	if setter == null:
		for slot in PRIORITY:
			if players[slot].is_bot:
				setter = players[slot]
				break
	if setter == null: return false
	var start := RING.find(_roster[setter])
	for i in 6:
		var p: Player = players[RING[(start + i) % 6]]
		roles[p] = ROLES[i]
		if ROLES[i] == "OP": opposite = p
	return sync(r)

func sync(r) -> bool:
	for p in players:
		if not is_instance_valid(p) or p.team_side != side or p.vacant or r.slots.get(p, -1) != _roster[p]:
			return false
	if chosen_player != null and chosen_player.is_bot: return false
	if not setter.is_bot and setter != chosen_player: return false
	_half_length = r.ball.court_half_l
	if runner and (not r.live or r.touch_count != 2 or r.touch_side != side or run_seq != r.ball.strike_seq \
			or not mobile(runner) or not runner.is_bot or _rotation != r.rot[side]):
		runner = null
	if _rotation != r.rot[side]:
		cancel_call()
		cancel_back()
		cancel_pin()
		_rotation = r.rot[side]
		zones.clear()
		bases.clear()
		outside = null
		middle = null
		_back_human = null
		var humans := 0
		_last_hitter = null
		var mask := 0
		for p in players:
			var slot: int = r.court_slot(p)
			if slot < 0 or slot > 5 or mask & (1 << slot): return false
			mask |= 1 << slot
			zones[p] = ZONES[slot]
			if not p.is_bot and not front(p):
				humans += 1
				_back_human = p
			var role: String = roles[p]
			if role.begins_with("OH"):
				bases[p] = 4 if front(p) else 6
				if front(p): outside = p
			elif role.begins_with("MB"):
				bases[p] = 3 if front(p) else 5
				if front(p): middle = p
			else:
				bases[p] = 2 if front(p) else 1
		if humans > 1: _back_human = null
		if outside == null or middle == null: return false
		clear()
	if r.live and r.touch_count == 3 and r.touch_side == side and roles.has(r.last_toucher):
		_last_hitter = r.last_toucher
	if back_target != null: _track_back(r)
	if _pin_by != null: _track_pin(r)
	if caller != null:
		if r.touch_side == side and r.touch_count >= 2:
			var sent: bool = _called_by != null and r.last_toucher == _called_by and r.last_touch_kind == 2
			cancel_call("sent" if sent else (_declined if _declined else "rescue"))
		elif not r.live or not r.serve_done:
			cancel_call()
		elif _call_strike >= 0 and r.ball.strike_seq != _call_strike:
			cancel_call("rescue")
		elif _called_by == null and Engine.get_physics_frames() > _call_until:
			cancel_call("expired")
		elif r.touch_side == side and r.touch_count == 1:
			_call_strike = r.ball.strike_seq
	if _strike >= 0 and not same_pass(r): clear()
	return true

func front(p: Player) -> bool:
	var z: int = zones[p]
	return z >= 2 and z <= 4

# A call can precede reception. It belongs to one first pass, independently
# of AI ownership changes (second() clears its transient planning data).
func call_for_set(p: Player, r) -> String:
	if not roles.has(p) or p.is_bot or p == setter: return "role"
	var lane := rear_lane(p)
	if not front(p) and lane == 0: return "back"
	if not r.live or not r.serve_done or (not r.serve_received and r.serve_side == side): return "wait"
	if r.touch_side == side and r.touch_count >= 2: return "late"
	if r.touch_side == side and r.touch_count == 1 and _set_started == r.ball.strike_seq:
		return "target" if _called_by != null else "late"
	if lane and p.in_front_zone(): return "line"
	call_result = ""
	_declined = ""
	caller = p
	called_lane = lane
	_call_strike = r.ball.strike_seq if r.touch_side == side and r.touch_count == 1 else -1
	_call_until = Engine.get_physics_frames() + 4 * Engine.physics_ticks_per_second
	return "requested"

func cancel_call(result := "") -> void:
	call_result = result
	_called_by = null
	_declined = ""
	caller = null
	_call_strike = -1
	_call_until = -1

func call_target(half_w: float, cx: float) -> Vector3:
	if called_lane: return rear_point(called_lane, half_w, cx)
	# A wide approach starts outside the sideline. Always lead an explicit
	# request back onto the court, using the lane shown on the player's tag.
	var x := float({4:-0.69, 3:-0.08, 2:0.69}[bases[caller]])
	return Vector3(cx + side * half_w * x, 0.0, side * 1.85)

func called_hitter(r, me: Player, _remaining: float, half_w: float, cx: float) -> Player:
	if not is_instance_valid(caller) or caller == me or not me.is_bot or not same_pass(r): return null
	if _call_strike >= 0 and _call_strike != r.ball.strike_seq: return null
	if me == _called_by: return caller
	if Engine.get_physics_frames() > _call_until or caller.is_bot: return null
	if not front(caller) and (not back_enabled or not called_lane or caller.in_front_zone()): return null
	if caller.sitting or caller.vacant or caller.knocked() or caller.getting_up() or caller.diving(): return null
	# Budget the flight of a high set as well as the time before the release.
	if gap(caller.global_position,call_target(half_w,cx)) > CALL_RANGE: return null
	return caller

func start_set(r, me: Player, half_w: float, cx: float, chosen: Player, level := 0) -> void:
	if r.touch_count != 1 or r.touch_side != side or not me.is_bot or organizer(r) != me: return
	if _set_started == r.ball.strike_seq: return
	_set_started = r.ball.strike_seq
	if chosen and not chosen.is_bot and chosen != caller:
		if chosen == outside:
			_pin_by = me
			_pin_pass = _set_started
		return
	if caller == null:
		var option := _rear_option(r, me, chosen, half_w, cx, level)
		if option:
			_begin_back(r, me, option, rear_lane(option), half_w, cx)
		return
	if called_hitter(r,me,0.0,half_w,cx) == null:
		if called_lane and caller.in_front_zone(): _declined = "line"
		else: _declined = "far" if gap(caller.global_position,call_target(half_w,cx)) > CALL_RANGE else "rescue"
		return
	_called_by = me
	if caller == outside:
		_pin_by = me
		_pin_pass = _set_started
	if called_lane: _begin_back(r, me, caller, called_lane, half_w, cx)
	call_result = "target"

func cancel_pin() -> void:
	_pin_by = null
	_pin_pass = -1
	pin_set = -1
	pin_point = Vector3.ZERO

func _pin_event(stage: String) -> void:
	if attack_event.is_valid():
		attack_event.call("pin stage=%s side=%d role=%s" % [stage, side, roles[outside]])

func _track_pin(r) -> void:
	var b: Ball = r.ball
	if not r.live or not r.serve_done or r.touch_side != side or outside.is_bot:
		cancel_pin()
		return
	if r.touch_count == 1 and b.strike_seq == _pin_pass: return
	# IDs can skip on a jump set. Bind the strike observed on contact.
	if r.touch_count != 2 or r.last_touch_kind != 2 or r.last_toucher != _pin_by \
			or b.strike_seq == _pin_pass or (pin_set >= 0 and pin_set != b.strike_seq) or not r.bots.has(_pin_by):
		cancel_pin()
		return
	# Validate the actual trajectory, not the forecast used for the preview.
	var ai = r.bots[_pin_by]
	var eta: float = ai._time_to_height(b, ai.SET_READ_HEIGHT)
	if pin_set < 0:
		if not is_finite(eta) or eta <= 0.0:
			cancel_pin()
			return
		pin_point = b.global_position + b.vel * eta
		pin_point.y = 0
		var width: float = (pin_point.x - b.court_center_x) * side / b.court_half_w
		var depth := pin_point.z * side
		if not pin_point.is_finite() or width > -0.22 or width < -1.15 or depth < 0.35 or depth > 4.35:
			cancel_pin()
			return
		pin_set = b.strike_seq
		_pin_event("hold")
	# Budget a full run, including the turn. Once released, never reclaim
	# the ball from a covering teammate on the same flight.
	var remaining := maxf(0.0, eta) if is_finite(eta) else 0.0
	if not mobile(outside) or gap(outside.global_position, pin_point) > 2.8 + 6.6 * remaining \
			or (b.vel.y < 0 and b.global_position.y < 2.55):
		_pin_event("rescue")
		cancel_pin()

# Numbers here are attack lanes seen from the player's own end of the court.
# They never replace service order, front/back eligibility or defensive bases.
func rear_lane(p: Player) -> int:
	if not back_enabled or not roles.has(p) or front(p): return 0
	if p == opposite: return 2
	if roles[p].begins_with("OH"): return 3
	return 0

func rear_point(lane: int, half_w: float, cx: float) -> Vector3:
	var x := 0.59 * half_w if lane == 2 else 0.0
	return Vector3(cx + side * x, 0.0, side * (_half_length / 3.0 + 1.35))

func _opening(r, x: float, level: int) -> float:
	var space := 3.0
	for q: Player in r.players:
		if q.team_side == side or q.vacant or q.sitting or q.diving() or q.knocked(): continue
		if absf(q.global_position.z) > 3.1: continue
		var lead := clampf(q.velocity.x * 0.25,-1.2,1.2) if level == 3 else 0.0
		space = minf(space,absf(q.global_position.x + lead - x))
	return space

# The gap straight in front of a deep hitter is only one option. Project
# two cross-court shots to the net, using the depth of the actual takeoff.
func _rear_opening(r, spot: Vector3, half_w: float, cx: float, level: int) -> float:
	var direct := _opening(r,spot.x,level)
	var best := direct
	var crossing := absf(spot.z) / (absf(spot.z) + _half_length * 0.68)
	for wing in [-0.72,0.0,0.72]:
		var x := lerpf(spot.x,cx + wing * half_w,crossing)
		best = maxf(best,_opening(r,x,level))
	return lerpf(direct,best,0.56)

# Make the final read on set press. A native human selection, a quick middle
# or a poor first pass has priority. Do not alternate plays on a random roll.
func _rear_option(r, me: Player, chosen: Player, half_w: float, cx: float, level: int) -> Player:
	if not back_enabled or me != setter or not setter_has_ball(r) or not r.serve_received: return null
	if _meeting.z * side > 4.5 or absf(_meeting.x - cx) > half_w: return null
	if not chosen or chosen == me or not roles.has(chosen) or not chosen.is_bot: return null
	if level >= 2 and chosen == middle and quick_ready(half_w,cx): return null
	var ready := front(chosen) and _in_time(chosen,0.35,half_w,cx)
	if ready and _last_hitter != null and not front(_last_hitter): return null
	var front_gap := _opening(r,_attack_x(chosen,half_w,cx),level) if ready else 0.0
	if level < 2 and ready: return null
	var best: Player
	var threshold := 0.55 if not ready else front_gap + (-0.20 if _last_hitter == chosen else 0.47)
	for q: Player in [bases.find_key(6),opposite]:
		if not q or not q.is_bot or front(q) or q == _last_hitter: continue
		if q.sitting or q.vacant or q.knocked() or q.getting_up() or q.diving() or q.in_front_zone(): continue
		var lane := rear_lane(q)
		var target := rear_point(lane,half_w,cx)
		var run := gap(q.global_position,target)
		var span := gap(_meeting,target)
		if run > 5.2 or span > 1.17 * half_w or span < 1.65: continue
		var score := _rear_opening(r,target,half_w,cx,level) - run * 0.08 - span * 0.04
		if q == opposite: score += 0.10
		if score > threshold:
			best = q
			threshold = score
	return best

func _begin_back(r, me: Player, q: Player, lane: int, half_w: float, cx: float) -> void:
	back_by = me
	back_target = q
	back_pass = r.ball.strike_seq
	back_set = -1
	back_lane = lane
	back_point = rear_point(lane, half_w, cx)
	_report_back("plan")

func _report_back(stage: String) -> void:
	if attack_event.is_valid():
		attack_event.call("rear stage=%s side=%d lane=%d role=%s" % [stage,side,back_lane,roles[back_target]])

func cancel_back() -> void:
	back_target = null
	back_by = null
	back_lane = 0
	back_pass = -1
	back_set = -1
	back_point = Vector3.ZERO

# Keep the run through the second touch. The ordinary first-pass plan is
# cleared as soon as that ball leaves the setter's hands.
func _track_back(r) -> void:
	if back_enabled and r.live and r.serve_done and r.touch_side == side:
		if r.touch_count == 1 and r.ball.strike_seq == back_pass: return
		if r.touch_count == 2 and r.last_toucher == back_by and r.last_touch_kind == 2:
			if back_set < 0:
				back_set = r.ball.strike_seq
				_report_back("set")
			if r.ball.strike_seq == back_set: return
		if back_set >= 0 and r.touch_count == 3 and r.last_toucher == back_target and r.last_touch_kind == 3:
			_report_back("hit")
			cancel_back()
			return
	_report_back("end")
	cancel_back()

func rear_receiver(r, landing: Vector3, eta: float) -> Player:
	if not back_enabled or not back_target or back_set < 0 or r.ball.strike_seq != back_set: return null
	if r.touch_count != 2 or r.touch_side != side or r.last_toucher != back_by: return null
	if not mobile(back_target) or (back_target.grounded() and back_target.in_front_zone()): return null
	if not landing.is_finite() or gap(landing,back_point) > 3.0: return null
	if gap(back_target.global_position,landing) > 2.5 + maxf(eta,0.0) * 5.9: return null
	return back_target

func clear() -> void:
	_read_target = null
	owner = null
	_choice = null
	_choice_by = null
	_behind = false
	_passer = null
	_strike = -1
	_released = false
	_lost_op = false
	_serve_id = -1
	_serve_frame = -1
	_receiver = null
	outlets.clear()

# A crossing can clear the transient last_toucher field. Only fall back if
# the team's contact history and this exact ball still identify the same player.
func first_contact(r) -> Player:
	if r.last_toucher != null: return r.last_toucher
	var p = r.ball.hit_by
	return p if roles.has(p) and r.team_last_toucher.get(side) == p else null

func same_pass(r) -> bool:
	return r.live and r.serve_done and r.touch_side == side and r.touch_count == 1 \
		and _strike == r.ball.strike_seq and _passer == first_contact(r)

func setter_has_ball(r) -> bool:
	return owner == setter and not _released and same_pass(r)

# If S dug the ball, check the relief setter. Only release OH if
# somebody else can actually reach the pass. A late save stays entirely native.
func organizer(r) -> Player:
	if not same_pass(r) or not mobile(owner): return null
	if not owner.is_bot and owner != chosen_player: return null
	if owner == setter and not _released: return setter
	if _passer == setter and owner != outside and owner != setter and covers(owner, _meeting, _eta):
		return owner
	return null

static func mobile(p: Player) -> bool:
	return is_instance_valid(p) and not (p.vacant or p.sitting or p.knocked() or p.getting_up() \
		or p.diving() or p.touch_barred_self)

static func gap(pos: Vector3, target: Vector3) -> float:
	return Vector2(pos.x - target.x, pos.z - target.z).length()

# Give humans priority whenever the game selects them. If they move away, S can
# still take this pass. After a late CPU hand-off, do not switch back to S.
func second(r, normal: Player, target: Vector3, eta: float, reachable: bool, op_ready := false) -> Player:
	if not same_pass(r):
		clear()
		_strike = r.ball.strike_seq
		_passer = first_contact(r)
	if not normal or not roles.has(normal) or not target.is_finite() or not is_finite(eta) or target.z * side < 0.2:
		clear()
		return normal
	# A selected human S or relief OP needs the same approach space as a bot.
	# Store the meeting point even when the stock game already called the human.
	if not normal.is_bot:
		if normal == chosen_player and (normal == setter or (normal == opposite and _passer == setter)):
			if owner != normal: _approach = normal.global_position
			_meeting = target
			_eta = eta
			if normal == setter: _released = false
		else:
			outlets.clear()
		owner = normal
		return normal
	if not _released and reachable and _passer != setter:
		if owner != setter:
			_approach = setter.global_position
		elif gap(_meeting, target) > 1.25:
			# A deflection or a sharp forecast change can put the ball on an outlet.
			outlets.clear()
			_approach = setter.global_position
		owner = setter
		_meeting = target
		_eta = eta
		return owner
	# A previous alternative may have reached the ball or been knocked down.
	# Recheck it before asking all the bots to keep yielding.
	_released = true
	outlets.clear()
	if _passer == setter:
		_meeting = target
		_eta = eta
		# An OP who can play the second contact frees both the middle and OH.
		# Once an emergency handoff is made, never reverse it late in flight.
		if not _lost_op and op_ready:
			owner = opposite
			return owner
		if owner == opposite and normal != opposite:
			_lost_op = true
			owner = null
	if owner == setter or owner == _passer or not mobile(owner) or not owner.is_bot \
			or gap(owner.global_position, target) > 1.1 + maxf(0.0, eta) * 6.5:
		owner = normal
	return owner

# Court-relative coordinates. The six legal slots stay in row and column order
# also when S starts in the back row on the far side of the net.
func formation(p: Player, half_w: float, half_l: float, cx: float) -> Vector3:
	var zone: int = zones[p]
	var role: String = roles[p]
	var col := -1 if zone in [4, 5] else (1 if zone in [2, 1] else 0)
	var x := col * half_w * (0.53 if front(p) else 0.58)
	var depth := 0.64
	if front(p):
		if p == setter: depth = 0.16
		elif role.begins_with("OH"): depth = 0.33
		elif role == "OP": depth = 0.28
		else: depth = 0.19
	elif p == setter:
		x *= 0.90
		depth = 0.48
	elif role.begins_with("OH"):
		depth = 0.67
	return Vector3(cx + side * x, 0.0, side * half_l * depth)

static func covers(p: Player, target: Vector3, eta: float) -> bool:
	if not mobile(p) or not target.is_finite() or not is_finite(eta): return false
	var distance := gap(p.global_position, target)
	return distance <= 1.05 or (eta > 0.16 and distance <= 0.78 + (eta - 0.10) * 5.9)

func _cost(p: Player, target: Vector3) -> float:
	var cost := gap(p.global_position, target)
	var role: String = roles[p]
	if p == setter: cost += 1.55
	elif role.begins_with("OH"): cost -= 0.50
	elif role.begins_with("MB") and front(p): cost += 0.35
	if _receiver == p: cost -= 0.45
	return cost

func choose_float(specialist: bool) -> bool:
	_serve_count += 1
	var gap_since := _serve_count - _last_float
	if _serve_count == 1 or gap_since == 1: return false
	if gap_since >= 3 or specialist:
		_last_float = _serve_count
		return true
	return false

# A roll shot falls faster after its apex. A normal parabola points beyond
# the sideline long enough for the right back to commit to the wrong dive.
func right_tip(r, half_w: float, cx: float) -> Vector3:
	var b: Ball = r.ball
	if not b.tip_drop or not r.serve_received or r.touch_side != -side or r.touch_count != 3:
		return Vector3.INF
	if not setter.is_bot or front(setter) or not mobile(setter): return Vector3.INF
	var pos := b.global_position
	if pos.z * side < 0.15 or b.vel.z * side <= 0.0 or pos.y < 0.85: return Vector3.INF
	var gravity: float = Ball.PHYS.gravity
	var fall: float = gravity * Ball.PHYS.tip_drop_gravity
	var rise := maxf(b.vel.y, 0.0) / gravity
	var height := pos.y + gravity * rise * rise * 0.5 - 0.95
	var vy := minf(0.0, b.vel.y)
	# The transition to steep descent is progressive around the apex.
	var eta := rise + (vy + sqrt(maxf(0.0, vy * vy + 2.0 * fall * height))) / fall
	eta += 0.055 * clampf(1.0 + vy / 5.0, 0.0, 1.0)
	var target := pos + b.vel * eta
	target.y = 0.0
	var width := (target.x - cx) * side / half_w
	var depth := target.z * side / _half_length
	if width < 0.47 or width > 1.01 or depth < 0.18 or depth > 0.53: return Vector3.INF
	var distance := gap(setter.global_position, target)
	if distance > 1.35 + eta * 7.0: return Vector3.INF
	for q: Player in players:
		if q == setter or not mobile(q): continue
		var d := gap(q.global_position, target)
		if d < 1.25 or d + 0.45 < distance or (not q.is_bot and d < distance + 0.65):
			return Vector3.INF
	return target

# Only share calls on the opponent's serve. A human or a ball on someone's
# hands takes priority. Keep the native pick for hard serves with no safe cover.
func reception(r, normal: Player, target: Vector3, eta: float, brain) -> Player:
	if r.serve_side == side or r.serve_received or not normal or not roles.has(normal): return normal
	if not normal.is_bot or not target.is_finite() or not is_finite(eta) or target.z * side < 0.2:
		return normal
	if _serve_id != r.ball.strike_seq:
		_serve_id = r.ball.strike_seq
		_receiver = null
		_serve_frame = -1
	var frame := Engine.get_physics_frames()
	if _serve_frame == frame and mobile(_receiver): return _receiver
	_serve_frame = frame
	var pick := normal
	var score := _cost(pick, target)
	if eta > 0.28 and gap(normal.global_position, target) > 1.12:
		for p in players:
			if not p.is_bot or p == normal or p == setter or not covers(p, target, eta): continue
			var cost := _cost(p, target)
			if cost + 0.12 >= score: continue
			if not brain._can_get_there(p, gap(p.global_position, target), eta): continue
			pick = p
			score = cost
	_receiver = pick
	return pick

# Offset the support target when a short first pass would send S through
# the receiver's landing spot. Coordinates are mirrored for the far team.
func approach(base: Vector3, incoming: Vector3, half_w: float, cx: float) -> Vector3:
	if gap(base, incoming) < 1.85:
		var away := float(side) if (base.x - incoming.x) * side >= 0.0 else -float(side)
		base.x = clampf(incoming.x + away * 1.95, cx - half_w * 0.7, cx + half_w * 0.7)
	return base

func _local(pos: Vector3, cx: float) -> Vector2:
	return Vector2((pos.x - cx) * side, pos.z * side)

# Only ask nearby front-row teammates to yield. Stay on the existing side of
# the running path, with a fixed outlet until the pass ends or is handed off.
func clear_lane(p: Player, native: Vector3, half_w: float, half_l: float, cx: float) -> Vector3:
	if not p.is_bot or p == setter or not front(p) or not mobile(p): return native
	if p == middle and left_pass(half_w, cx):
		# A short sidestep to the left would trap both hitters at 4. Pass on
		# the open side of S and rejoin the middle on the setter's right.
		outlets.erase(p)
		var position := _local(p.global_position, cx)
		if position.x >= -0.12 * half_w: return native
		var near := minf(_approach.z * side, _meeting.z * side)
		var depth := 0.86 if near > 1.85 else clampf(_meeting.z * side + 1.75, 2.9, half_l * 0.34)
		if absf(depth - position.y) > 0.72:
			native.x = cx + side * (position.x + 0.85)
		native.z = side * depth
		return native
	if outlets.has(p): return outlets[p]
	if _eta < 0.32: return native
	var here := _local(p.global_position, cx)
	var start := _local(_approach, cx)
	var end := _local(_meeting, cx)
	var dest := _local(native, cx)
	var closest := Geometry2D.get_closest_point_to_segment(here, start, end)
	var next := Geometry2D.get_closest_point_to_segment(dest, start, end)
	if here.distance_to(closest) > 2.15 and dest.distance_to(next) > 1.85 \
			and Geometry2D.segment_intersects_segment(here, dest, start, end) == null:
		return native
	# Prefer a short step out of the way. A full cross-court switch here can
	# send two attackers into the same lane before the second touch.
	var role: String = roles[p]
	var wide := role == "OP" or role.begins_with("OH")
	var anchor_x := 0.0
	if wide: anchor_x = half_w * (0.73 if role == "OP" else -0.73)
	var anchor := Vector2(anchor_x, half_l * (0.23 if wide else 0.15))
	var away := here - closest
	if away.length_squared() < 0.04:
		away = Vector2(-1.0 if anchor.x < closest.x else 1.0, 0.0)
	var radial := closest + away.normalized() * 2.25
	var wing := -1.0 if away.x < 0.0 else 1.0
	var options := [radial, Vector2(closest.x + wing * 2.25, anchor.y),
		here + Vector2(wing * 1.7, 1.8), here + Vector2(0, 2.4),
		here - Vector2(0, 2.25), here.move_toward(anchor, 2.1)]
	var best := here
	var best_cost := INF
	for option in options:
		var point: Vector2 = here.move_toward(option, 2.65)
		point.x = clampf(point.x, -half_w * 0.92, half_w * 0.92)
		point.y = clampf(point.y, 0.85, half_l * 0.55)
		var path := Geometry2D.get_closest_point_to_segment(point, start, end)
		var cost := maxf(0.0, 2.05 - point.distance_to(path)) * 6.0
		cost += 0.55 * point.distance_to(here) + 0.3 * point.distance_to(anchor)
		if Geometry2D.segment_intersects_segment(here, point, start, end) != null:
			cost += 3.0
		for mate in players:
			if mate == p or mate == setter or not front(mate): continue
			var other := _local(outlets.get(mate, mate.global_position), cx)
			cost += maxf(0.0, 1.65 - point.distance_to(other)) * 5.0
		if cost < best_cost:
			best = point
			best_cost = cost
	var spot := Vector3(cx + side * best.x, 0.0, side * best.y)
	outlets[p] = spot
	return spot

# Defend our left, deep middle and right with MB, OH and S/OP respectively.
# A small read of the *opposing set* adjusts the wings without chasing the ball.
func defense(p: Player, half_w: float, half_l: float, cx: float, threat: float) -> Vector3:
	var zone: int = bases[p]
	var lane := -1.0 if zone in [4, 5] else (1.0 if zone in [2, 1] else 0.0)
	var x := lane * 0.56
	var z := 0.14
	if zone == 6:
		x = 0.12 * threat
		z = 0.775
	elif zone in [1, 5]:
		var line := maxf(lane * threat, 0.0)
		x = lane * (0.60 + 0.15 * line)
		z = 0.625 + 0.045 * line - 0.08 * maxf(-lane * threat, 0.0)
	elif zone == 3:
		x = 0.25 * threat
		z = 0.105
	else:
		# The off-blocker shades a short cross-court tip.
		z += 0.13 * maxf(-lane * threat, 0.0)
		# When the pins exchange sides, stagger the crossing behind the middle.
		if (p.global_position.x - cx) * side * lane < half_w * 0.18 and absf(threat) < 0.22:
			z = 0.28 if zone == 4 else 0.19
	return Vector3(cx + side * x * half_w, 0, side * z * half_l)

# The near wing moves up to cover a rebound while 6 protects the deep ball.
func cover_attack(p: Player, half_w: float, half_l: float, cx: float, attack: float) -> Vector3:
	var zone: int = bases[p]
	if zone == 6:
		return Vector3(cx + side * 0.17 * attack * half_w, 0, side * half_l * 0.69)
	var lane := -1.0 if zone == 5 else 1.0
	var x := lane * 0.50 + 0.12 * attack
	var z := 0.55 - 0.13 * maxf(lane * attack, 0.0)
	return Vector3(cx + side * x * half_w, 0, side * z * half_l)

# A static human may still be in a teammate's defensive lane. Close that
# gap gradually and restore the base as soon as the human switches. Never
# change the actual role, reception, or blocking assignments.
func back_spacing(p: Player, target: Vector3, half_w: float, half_l: float, cx: float, direction: float, attack: bool) -> Vector3:
	if not _back_human or p == _back_human or front(p) or _back_human.sitting: return target
	if _back_human.diving() or _back_human.knocked() or _back_human.getting_up(): return target
	var pos := _local(_back_human.global_position, cx)
	var lane := -0.60 if bases[p] == 5 else (0.60 if bases[p] == 1 else 0.0)
	var error := absf(pos.x / half_w - lane)
	if error >= 0.37 or pos.y <= 0.37 * half_l: return target
	var amount := (1.0 - smoothstep(0.13, 0.37, error)) * smoothstep(0.37, 0.55, pos.y / half_l)
	var spot := cover_attack(_back_human, half_w, half_l, cx, direction) if attack \
		else defense(_back_human, half_w, half_l, cx, direction)
	var shifted := target.lerp(spot, amount * 0.90)
	# Cross in front of an OH moving back towards 6 instead of meeting head-on.
	if bases[_back_human] == 6 and lane != 0.0 and pos.y > 0.5 * half_l:
		var passing := smoothstep(0.06, 0.19, error) * (1.0 - smoothstep(0.31, 0.37, error))
		shifted.z = side * lerpf(shifted.z * side, minf(shifted.z * side, pos.y - 2.15), passing)
	return shifted

# Judge where the set will be made, not where the passer dug the ball.
func left_pass(half_w: float, cx: float) -> bool:
	if owner == null: return false
	var edge := 0.29 if _behind else 0.35
	return (_meeting.x - cx) * side < -half_w * edge and _meeting.z * side > 0.2

func approach_lane(p: Player, half_w: float, half_l: float, cx: float) -> Vector3:
	var zone: int = bases[p]
	if zone == 3:
		return Vector3(_attack_x(p, half_w, cx), 0, side * half_l * 0.15)
	var wing := -1.0 if zone == 4 else 1.0
	var here := _local(p.global_position, cx)
	var x := wing * half_w * 0.77
	var z := half_l * 0.265
	if zone == 4 and left_pass(half_w, cx):
		x = -half_w * 0.86
		z = half_l * 0.32
	# An outside starting in 2 or 3 passes behind S and the middle, then opens
	# up near the sideline. Stay off the setter's line on a pass off the net.
	if here.x * wing < 0.31 * half_w:
		var depth := maxf(owner.global_position.z * side, _meeting.z * side) if owner else setter.global_position.z * side
		z = clampf(depth + 1.6, half_l * 0.31, half_l * 0.45)
		if zones[opposite] == 4 and zone == 4: z += half_l * 0.10
		if here.y < z - 0.85:
			x = here.x + wing * minf(1.3, absf(here.x - x))
	return Vector3(cx + side * x, 0, side * z)

func _attack_x(p: Player, half_w: float, cx: float) -> float:
	var zone: int = bases[p]
	var lane := -0.69 if zone == 4 else (0.69 if zone == 2 else -0.08)
	if zone == 3 and left_pass(half_w, cx): lane = 0.16
	return cx + side * half_w * lane

func wide_outlet(p: Player, half_w: float, cx: float) -> bool:
	return owner != null and bases[p] in [2, 4] and absf(_meeting.x - _attack_x(p, half_w, cx)) > half_w * 0.48

func _in_time(p: Player, remaining: float, half_w: float, cx: float) -> bool:
	if not is_instance_valid(p) or p.sitting or p.vacant or p.knocked() or p.getting_up() or p.diving(): return false
	var target := Vector3(_attack_x(p, half_w, cx), 0, side * 1.8)
	return gap(p.global_position, target) <= 3.4 + remaining * 5.5

# Respect human calls. On a switch or a relief set, prefer a reachable OH.
# After a left-side attack let the stock AI choose a different option.
func hitter(r, me: Player, normal: Player, remaining: float, half_w: float, cx: float, level := 0) -> Player:
	if organizer(r) != me: return normal
	if normal and (not roles.has(normal) or (not normal.is_bot and normal != caller)): return normal
	var requested := called_hitter(r, me, remaining, half_w, cx)
	if requested: return requested
	if not normal or not normal.is_bot: return normal
	# Offer a set to a ready front-row human in the selected attacking lane.
	# Respect the native human call above and avoid forcing consecutive sets.
	var human := chosen_player
	if human != null and human != setter and human != me and front(human) and human != _last_hitter \
			and not (human.sitting or human.knocked() or human.getting_up() or human.diving()):
		var depth := human.global_position.z * side
		if depth >= 0.25 and depth <= 4.3 and absf(human.global_position.x - _attack_x(human,half_w,cx)) <= 1.85:
			return human
	if level >= 2 and me == setter and me.is_bot and _meeting.z * side <= 4.5:
		var target := read_set(r, remaining, half_w, cx, level)
		if target: return target
	var behind := left_pass(half_w, cx)
	if _choice_by != me or _behind != behind:
		_choice_by = me
		_behind = behind
		_choice = null
	if _choice != null and _in_time(_choice, remaining, half_w, cx):
		return _choice
	# The setter is crowded against 4. Send the ball back across the setter
	# to the right pin, or a shorter distance to the middle on the right.
	if behind:
		for q in [opposite, middle]:
			if q == me or not q.is_bot or not front(q): continue
			if _in_time(q, remaining, half_w, cx):
				_choice = q
				return q
		return normal
	if not outside.is_bot: return normal
	var need_left: bool = (zones[outside] != 4 or me == opposite or _last_hitter != null) and _last_hitter != outside
	if (need_left or not front(normal)) and _in_time(outside, remaining, half_w, cx):
		_choice = outside
	elif normal != me and front(normal) and _in_time(normal, remaining, half_w, cx):
		_choice = normal
	else:
		_choice = null
	return _choice if _choice != null else normal

# Use visible positions only. Commit once the pass is stable so the hitters
# can approach. A stranded hitter or a new meeting point triggers a fresh read.
func read_set(r, remaining: float, half_w: float, cx: float, level: int) -> Player:
	if _read_target and gap(_read_from, _meeting) < 1.1 and _in_time(_read_target, remaining, half_w, cx):
		return _read_target
	_read_target = null
	_read_from = _meeting
	var best := -INF
	for p: Player in [outside, middle, opposite]:
		if not p.is_bot or not front(p) or not _in_time(p, remaining, half_w, cx): continue
		var x := _attack_x(p, half_w, cx)
		var run := gap(p.global_position, Vector3(x, 0.0, 1.8 * side))
		var span := absf(_meeting.x - x)
		if span > half_w * 1.25: continue
		var free := 3.0
		var pressure := 0.0
		for q: Player in r.players:
			if q.team_side == side or q.vacant or q.sitting or q.knocked() or q.diving(): continue
			if absf(q.global_position.z) > 3.1: continue
			var shift := clampf(q.velocity.x * 0.25, -1.2, 1.2) if level == 3 else 0.0
			var d := absf(q.global_position.x + shift - x)
			free = minf(free, d)
			pressure += maxf(0.0, 1.0 - d / 2.55)
		var score := free * 0.8 - pressure * 1.15 - run * 0.19 - span * 0.065
		if p == _last_hitter: score -= 0.95
		if p == opposite and _meeting.x * side < cx * side: score += 0.6
		if p == middle: score += 0.85 if quick_ready(half_w, cx) else -0.45
		if score > best:
			best = score
			_read_target = p
	return _read_target

func quick_ready(half_w: float, cx: float) -> bool:
	if not middle.is_bot or not mobile(middle) or _meeting.z * side > 3.4: return false
	# The MB often sidesteps to clear S. Meet that approach instead of
	# demanding a return to the exact centre before the ball leaves S.
	var pos := middle.global_position
	return pos.z * side >= 0.35 and pos.z * side <= 4.1 and absf(pos.x - cx) <= half_w * 0.46 \
		and gap(_meeting, pos) <= 3.85 and pos.y < 0.5

func set_target(p: Player, native: Vector3, remaining: float, half_w: float, cx: float) -> Vector3:
	if p and p == caller and (not called_lane or not p.in_front_zone()) and gap(p.global_position,call_target(half_w,cx)) <= CALL_RANGE:
		return call_target(half_w,cx)
	if not p or not p.is_bot or not roles.has(p) or not front(p) or p == setter: return native
	if native.z * side < 0.2 or not _in_time(p, remaining, half_w, cx): return native
	var x := _attack_x(p, half_w, cx)
	var pos := p.global_position
	# Retain some original spread, while leading the hitter into their own lane.
	x += clampf((native.x - pos.x) * 0.35, -0.48, 0.48)
	var z := clampf(native.z * side, 1.35, 2.2)
	return Vector3(x, native.y, z * side)
