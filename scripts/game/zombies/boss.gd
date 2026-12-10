extends "res://scripts/game/zombies/zombie.gd"
## Modul: Zombies (scripts/game/zombies).
## Der Boss „Der Einheizer“ (Abschnitt 36): ein großer Zombie mit zwei eigenen Angriffen.
## - Druckwelle: Er holt aus, ein Ring am Boden zeigt, wie weit sie reicht. Wer am Ende des
##   Ausholens am Boden im Ring steht und keine Wand dazwischen hat, nimmt Schaden. Springen oder
##   Weglaufen weicht aus.
## - Verstärkung: Bei festen Anteilen seines Lebens ruft er Sprinter (Events.boss_summoned, der
##   WaveManager stellt sie in die Welle).
## Sein normaler Schlag, Wegfindung und Schadensweg kommen von zombie.gd. Rückstoß, Verlangsamung
## und Brand wirken nur schwach. Alle Zahlen stehen in balance.gd (BOSS_*).

const Fx := preload("res://scripts/game/fx/fx.gd")

## Ring der Druckwelle: Ecken, Höhe über dem Boden, innerer Rand des Reifens und Farben.
const RING_SEGMENTS: int = 40
const RING_LIFT: float = 0.06
const RING_INNER: float = 0.9
const RING_EDGE_COLOR: Color = Color(1.0, 0.12, 0.18, 0.9)
const RING_FILL_COLOR: Color = Color(1.0, 0.5, 0.05, 0.34)

## Reifen und Füllung (Radius 1), für alle Bosse geteilt. Dieselbe Material-Art wie der
## Bodenschatten, also kein neuer Shader.
static var _edge_mesh: ArrayMesh = null
static var _fill_mesh: ArrayMesh = null

## Restzeit des Ausholens zur Druckwelle, < 0 = er holt nicht aus.
var _stomp_left: float = -1.0
var _stomp_cooldown_left: float = Balance.BOSS_STOMP_FIRST_DELAY
## So oft hat er schon Verstärkung gerufen.
var _summons_done: int = 0
var _ring: Node3D
var _ring_fill: MeshInstance3D


func setup(_type: String, wave_number: int) -> void:
	super(WavePlan.TYPE_BOSS, wave_number)
	body_radius = Balance.BOSS_BODY_RADIUS


## Holt der Boss gerade zur Druckwelle aus?
func is_stomping() -> bool:
	return _stomp_left >= 0.0


func apply_knockback(impulse: Vector3) -> void:
	super(impulse * Balance.BOSS_KNOCKBACK_FACTOR)


func despawn() -> void:
	_stop_stomp()
	super()


func _die(info: Dictionary) -> void:
	_stop_stomp()
	super(info)


func _physics_process(delta: float) -> void:
	if not is_dead:
		_tick_summon()
		_tick_stomp(delta)
	super(delta)


## Verstärkung rufen, sobald das Leben unter die nächste Schwelle gefallen ist.
func _tick_summon() -> void:
	var share: float = hp / maxf(max_hp, 0.001)
	while _summons_done < Balance.BOSS_SUMMON_AT.size() and share <= Balance.BOSS_SUMMON_AT[_summons_done]:
		_summons_done += 1
		Events.boss_summoned.emit(WavePlan.summon_count(wave))


func _tick_stomp(delta: float) -> void:
	if _stomp_left >= 0.0:
		_stomp_left -= delta
		if _stomp_left <= 0.0:
			_stomp()
		else:
			_update_ring()
		return
	_stomp_cooldown_left = maxf(0.0, _stomp_cooldown_left - delta)
	if _stomp_cooldown_left > 0.0 or _windup_left >= 0.0 or not is_on_floor():
		return
	var target: Node3D = _find_target()
	if target == null or not _within(target, Balance.BOSS_STOMP_TRIGGER):
		return
	_stomp_left = Balance.BOSS_STOMP_WINDUP
	_show_ring()
	Events.boss_stomp_started.emit(self)


## Die Druckwelle schlägt ein.
func _stomp() -> void:
	_stop_stomp()
	_stomp_cooldown_left = Balance.BOSS_STOMP_COOLDOWN
	_strike_left = STRIKE_TIME
	var hit: bool = false
	var target: Node3D = _find_target()
	if target != null and _within(target, Balance.BOSS_STOMP_RADIUS) and _on_ground(target):
		Events.player_struck.emit(global_position)
		target.call("take_damage", Balance.BOSS_STOMP_DAMAGE * WavePlan.damage_factor(wave))
		hit = true
	if is_inside_tree():
		Fx.shockwave(Fx.root_of(self), global_position, Balance.BOSS_STOMP_RADIUS)
	Events.boss_stomped.emit(global_position, Balance.BOSS_STOMP_RADIUS, hit)


func _stop_stomp() -> void:
	_stomp_left = -1.0
	if is_instance_valid(_ring):
		_ring.visible = false


## Steht das Ziel in diesem Umkreis, etwa auf gleicher Höhe und ohne Wand dazwischen?
func _within(target: Node3D, radius: float) -> bool:
	var offset: Vector3 = target.global_position - global_position
	if absf(offset.y) > Balance.BOSS_STOMP_HEIGHT:
		return false
	return Vector2(offset.x, offset.z).length() <= radius and _has_clear_reach(target)


func _on_ground(target: Node3D) -> bool:
	return not target.has_method("is_on_floor") or bool(target.call("is_on_floor"))


## Beim Ausholen steht er.
func _move(delta: float, walk: Vector3) -> void:
	super(delta, Vector3.ZERO if is_stomping() else walk)


## Während der Druckwelle schlägt er nicht zusätzlich zu.
func _tick_attack(delta: float, target: Node3D, distance: float, height_diff: float, reach_clear: bool) -> void:
	if is_stomping():
		_windup_left = -1.0
		return
	super(delta, target, distance, height_diff, reach_clear)


## Beim Ausholen zur Druckwelle: Arme langsam hoch, so lange wie die Warnung dauert.
func _pose_body(delta: float) -> void:
	if not is_stomping():
		super(delta)
		return
	var progress: float = 1.0 - clampf(_stomp_left / Balance.BOSS_STOMP_WINDUP, 0.0, 1.0)
	_body.pose_alive(delta, 0.0, progress, -1.0, Vector3.ZERO, _spawn_grow)


func _pose_interval() -> float:
	return 0.0 if is_stomping() else super()


# --- Ring am Boden (nur Optik) ----------------------------------------------------------------

## Zeigt den Ring. Er entsteht erst bei der ersten Druckwelle.
func _show_ring() -> void:
	if not is_instance_valid(_ring):
		_build_ring()
	_ring.visible = true
	_update_ring()


## Die Füllung wächst mit dem Ausholen bis an den Reifen: Dann schlägt es ein.
func _update_ring() -> void:
	if not is_instance_valid(_ring_fill):
		return
	var progress: float = 1.0 - clampf(_stomp_left / Balance.BOSS_STOMP_WINDUP, 0.0, 1.0)
	var size: float = maxf(progress, 0.05)
	_ring_fill.scale = Vector3(size, 1.0, size)


func _build_ring() -> void:
	if _edge_mesh == null:
		_edge_mesh = _make_ring_mesh(RING_INNER, RING_EDGE_COLOR)
		_fill_mesh = _make_ring_mesh(0.0, RING_FILL_COLOR)
	_ring = Node3D.new()
	_ring.name = "StompRing"
	_ring.position = Vector3(0.0, RING_LIFT, 0.0)
	_ring.scale = Vector3(Balance.BOSS_STOMP_RADIUS, 1.0, Balance.BOSS_STOMP_RADIUS)
	var edge: MeshInstance3D = MeshInstance3D.new()
	edge.name = "Edge"
	edge.mesh = _edge_mesh
	edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.add_child(edge)
	_ring_fill = MeshInstance3D.new()
	_ring_fill.name = "Fill"
	_ring_fill.mesh = _fill_mesh
	_ring_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.add_child(_ring_fill)
	add_child(_ring)


## Flache Kreisscheibe (inner = 0) oder Reifen mit Außenradius 1, von oben sichtbar.
static func _make_ring_mesh(inner: float, color: Color) -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	for i: int in RING_SEGMENTS:
		var angle: float = TAU * float(i) / float(RING_SEGMENTS)
		var out: Vector3 = Vector3(cos(angle), 0.0, sin(angle))
		vertices.append(out * inner)
		vertices.append(out)
		colors.append(color)
		colors.append(color)
	for i: int in RING_SEGMENTS:
		var a: int = i * 2
		var b: int = ((i + 1) % RING_SEGMENTS) * 2
		# Von oben gesehen im Uhrzeigersinn: Nur so zeigt die Fläche nach oben und ist zu sehen.
		indices.append_array(PackedInt32Array([a, b + 1, b, a, a + 1, b + 1]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.surface_set_material(0, material)
	return mesh
