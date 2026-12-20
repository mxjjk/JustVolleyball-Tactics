extends Node
# One immutable profile per role, shared by the menu, both teams and the tests.
# Keep Player.FEEL and Ball.PHYS untouched. They are shared by every player.
enum Stat { RUN, JUMP, POWER, AIM, BLOCK, PASS, SET, DIVE }
const PROFILES := {
	"OH": [105, 105, 108, 110, 100, 112, 100, 110],
	"MB": [ 95, 112, 100, 100, 115,  95,  90,  95],
	"OP": [100, 108, 115, 105, 105, 100,  95, 100],
	"S":  [110,  95,  90,  95,  95, 105, 120, 105],
}
var profiles := {}
var _participants := []
var _controller: Node
var _starts := {}
var _blocks := {}
var _frame := -1
var _last_strike := -1

static func profile(role: String) -> Array:
	return PROFILES[role.left(2)]

func _ready() -> void:
	_controller = get_parent()
	process_physics_priority = 50
	set_physics_process(false)

func attach(teams: Dictionary) -> void:
	for team in teams.values():
		for p: Player in team.players:
			_participants.append(p)
			if _controller.attributes_on:
				profiles[p] = profile(team.roles[p])
				p.jumped.connect(_jump.bind(p))
			p.touched.connect(_touch.bind(p))
	set_physics_process(_controller.attributes_on)

func detach() -> void:
	set_physics_process(false)
	for p in _participants:
		if not is_instance_valid(p): continue
		if profiles.has(p): p.jumped.disconnect(_jump.bind(p))
		p.touched.disconnect(_touch.bind(p))
	_participants.clear()
	profiles.clear()
	_starts.clear()
	_blocks.clear()
	_frame = -1
	_last_strike = -1

func _live() -> bool:
	return _controller.attributes_on and _match_live()

func _match_live() -> bool:
	if not _controller.active: return false
	var m = _controller._main
	if not _controller._eligible(m) or m._phase != 4: return false
	var r = m._rally
	return r.live and r.serve_done and is_instance_valid(r.ball)

# Capture the actual step around Main's physics tick. Never scale a serve,
# a teleport, a collision recoil, an airborne drift or a stationary frame.
func begin_step() -> void:
	if not _live(): return
	_frame = Engine.get_physics_frames()
	for p: Player in profiles:
		_starts[p] = p.global_position
		_blocks[p] = p._block_time

func _physics_process(delta: float) -> void:
	if _frame != Engine.get_physics_frames() or not _live(): return
	_frame = -1
	for p: Player in profiles:
		if not is_instance_valid(p) or p.vacant or p.sitting or p.knocked() or p.getting_up(): continue
		var stats: Array = profiles[p]
		if p.block_live() and p._block_time > _blocks[p]:
			# Change the duration of a well-timed block, preserving the windup.
			var live := minf(delta, p._block_time - Player.FEEL.block_windup)
			p._block_time += maxf(0.0, live) * (100.0 / stats[Stat.BLOCK] - 1.0)
		if not p.grounded(): continue
		var dive := p.diving()
		if not dive and p._move_intent.is_zero_approx(): continue
		var scale: float = stats[Stat.DIVE if dive else Stat.RUN] * 0.01 - 1.0
		if is_zero_approx(scale): continue
		var step: Vector3 = p.global_position - _starts[p]
		step.y = 0.0
		var travel := Vector3(p.velocity.x, 0.0, p.velocity.z) * delta
		if step.is_zero_approx() or step.dot(travel) <= 0.0 or step.length() > 18.0 * delta: continue
		if not dive and Vector2(step.x, step.z).dot(p._move_intent) <= 0.0: continue
		var correction := step.limit_length(travel.length()) * scale
		if (p.global_position.z + correction.z) * p.team_side < 0.5: continue
		p.move_and_collide(correction)

func _jump(_bam: bool, p: Player) -> void:
	if not _live() or p.velocity.y <= 0.0: return
	# For a ballistic jump, height is proportional to launch speed squared.
	p.velocity.y *= sqrt(profiles[p][Stat.JUMP] * 0.01)

func _touch(kind: int, p: Player) -> void:
	if not _match_live() or kind not in [Player.TouchKind.SPIKE, Player.TouchKind.BUMP, Player.TouchKind.SET]: return
	var r = _controller._main._rally
	var b: Ball = r.ball
	if b.hit_by != p or b.last_hit_kind != kind or not r.serve_received or _last_strike == b.strike_seq: return
	_last_strike = b.strike_seq
	if b.tip_drop or not is_zero_approx(b.curve) or not b.vel.is_finite(): return
	var aim := p.aim_point
	if not aim.is_finite(): return
	if kind == Player.TouchKind.SPIKE:
		if p._spike_light or b.vel.z * p.team_side >= 0.0 or aim.z * p.team_side >= 0.0: return
		if p.is_bot: _match_swing(p, b, aim)
		if _controller.attributes_on: _spike(b, aim, profiles[p])
	elif _controller.attributes_on and aim.z * p.team_side >= 0.5:
		var stats: Array = profiles[p]
		if r.touch_count == 1:
			_control(b, aim, 1.55, stats[Stat.PASS])
		elif r.touch_count == 2:
			_control(b, aim, 3.45 if p.last_touch_quick else 4.35, stats[Stat.SET])

# Native bot swings omit the player's approach multiplier. Keep the actual
# charge, combo, momentum and target. Re-solve only the velocity (never hit
# the ball twice) before applying the common role profile, even with F6 off.
func _match_swing(p: Player, b: Ball, aim: Vector3) -> void:
	if p._armed_power <= 0.0 or p.last_touch_charge <= 0.0 or b.last_hit_power <= 0.0: return
	var factor := p._approach_factor()
	var power := b.last_hit_power * factor
	var origin := b.global_position
	var normal := Ball.solve_launch(origin, aim, Player.TouchKind.SPIKE, b.last_hit_power, false)
	var assist := normal.distance_squared_to(b.vel) > 0.0001
	if assist:
		normal = Ball.solve_launch(origin, aim, Player.TouchKind.SPIKE, b.last_hit_power, false, Vector2.ZERO, true)
	var v := Ball.solve_launch(origin, aim, Player.TouchKind.SPIKE, power, false, Vector2.ZERO, assist)
	if not v.is_finite() or not normal.is_finite(): return
	b.vel += v - normal
	b.spike_lock = Ball.spike_lock_for(Player.TouchKind.SPIKE, b.vel)
	b.last_hit_power = power
	p.last_touch_power = power

# Reduce the existing miss at playable height, without adding random error,
# changing hang time, or converting an intentional free ball into a pass.
func _control(b: Ball, aim: Vector3, height: float, rating: int) -> void:
	if rating == 100 or b.vel.y <= 0.0: return
	var g: float = Ball.PHYS.gravity
	var disc := b.vel.y * b.vel.y + 2.0 * g * (b.global_position.y - height)
	# A flat set can peak below a high attacker's reach. Read its apex then.
	var t := (b.vel.y + sqrt(maxf(0.0, disc))) / g
	var miss := aim - (b.global_position + b.vel * t)
	miss.y = 0
	if t < 0.25 or miss.length() > 2.5: return
	b.vel += miss.limit_length(1.4) * ((rating - 100) * 0.02 / t)

func _spike(b: Ball, aim: Vector3, stats: Array) -> void:
	var pos := b.global_position
	var original := b.vel
	var g: float = Ball.PHYS.gravity
	if pos.y <= Ball.PHYS.radius: return
	var t := (original.y + sqrt(original.y * original.y + 2.0 * g * (pos.y - Ball.PHYS.radius))) / g
	if t < 0.08: return
	var v := original
	# A controlled swing keeps a near-line shot closer to the line. Do not
	# steer deliberate cross-court shots, extreme misses or curved swings.
	var edge: float = b.court_half_w - 0.20
	var miss := b.court_center_x + clampf(aim.x - b.court_center_x, -edge, edge) - (pos.x + v.x * t)
	if absf(miss) <= 1.5: v.x += miss * ((stats[Stat.AIM] - 100) * 0.03 / t)
	# Preserve the landing depth under gravity. Fade the extra pace on a
	# marginal shot so that a previously clear ball still clears the net.
	var pace: float = stats[Stat.POWER] * 0.01
	var crossing := -pos.z / v.z
	if pace > 1.0 and crossing > 0.0 and crossing < t:
		var clearance := pos.y + v.y * crossing - 0.5 * g * crossing * crossing - Ball.PHYS.net_height - Ball.PHYS.radius
		var loss := 0.5 * g * crossing * (t - crossing) * (1.0 - 1.0 / (pace * pace))
		if clearance < loss + 0.08: pace = 1.0
	v *= pace
	v.y -= 0.5 * g * t * (pace - 1.0 / pace)
	b.vel = v
