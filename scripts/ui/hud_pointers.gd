extends Control
## Richtungsanzeigen des HUD (Abschnitt 31). Besitzer: Oberfläche.
##
## Zwei Hilfen, beide nur Anzeige, keine Spielregel:
##   1. Schadensrichtung: Trifft ein Zombie den Spieler, zeigt ein roter Bogen um die Bildmitte
##      HIT_TIME Sekunden lang, aus welcher Richtung der Schlag kam (oben = vorn, unten = hinten).
##      Der Bogen dreht sich mit, wenn der Spieler sich dreht.
##   2. Letzte Zombies: Sind höchstens LAST_ZOMBIES Zombies der Welle übrig, bekommt jeder lebende
##      Zombie eine gelbe Marke. Im Bild schwebt ein Winkel über seinem Kopf (auch durch Wände),
##      außerhalb des Bilds zeigt ein Pfeil am Bildrand in seine Richtung.
##
## Das HUD füttert die Anzeige: note_strike(spot) bei Events.player_struck, confirm_strike()
## bei Events.player_damaged (erst dann gilt der Schlag), set_zombies_left(left), clear().
## Gezeichnet wird nur mit einer 3D-Kamera im Viewport: Headless und in Menüs passiert nichts.
## Die Kamera lässt sich für Tests mit view_override ersetzen.

const Balance := preload("res://scripts/core/balance.gd")

## So lange bleibt ein Bogen der Schadensrichtung stehen (Sekunden) und so viele gibt es höchstens.
const HIT_TIME: float = 1.1
const HIT_MAX: int = 4
## Bogen: Abstand von der Bildmitte, halbe Breite (Bogenmaß) und Strichstärke.
const HIT_RADIUS: float = 118.0
const HIT_HALF_SPAN: float = 0.36
const HIT_WIDTH: float = 9.0
## Zwei Schläge aus fast derselben Richtung (Bogenmaß) frischen den vorhandenen Bogen auf.
const HIT_MERGE_ANGLE: float = 0.3
## Ab so wenigen übrigen Zombies der Welle erscheinen die Marken.
const LAST_ZOMBIES: int = 3
## Abstand der Rand-Pfeile vom Bildrand und Größe der Marken (Pixel).
const EDGE_MARGIN: float = 54.0
const ARROW_SIZE: float = 20.0
const HEAD_MARK_SIZE: float = 11.0
## So weit über dem Kopf schwebt die Marke (Meter) und so weit über dem projizierten Punkt (Pixel).
const HEAD_MARK_LIFT: float = 0.25
const HEAD_MARK_GAP: float = 14.0
## Rand, in dem ein Zombie schon als "außerhalb des Bilds" gilt (Pixel).
const SCREEN_INSET: float = 26.0
const COL_HIT: Color = Color(1.0, 0.18, 0.16)
const COL_MARK: Color = Color(1.0, 0.87, 0.1)
const COL_INK: Color = Color(0.06, 0.03, 0.13)

## Übrige Zombies der Welle (aus Events.zombies_left_changed), -1 = keine Welle.
var zombies_left: int = -1
## Für Tests: ersetzt die Kamera. { "origin": Vector3, "forward": Vector3, "right": Vector3 }
## (forward und right waagerecht). Leer = echte Kamera. Mit Ersatz gibt es nur Rand-Pfeile.
var view_override: Dictionary = {}

## Bögen der Schadensrichtung: { "position": Vector3, "left": float }.
var _hits: Array[Dictionary] = []
var _pending: Vector3 = Vector3.ZERO
var _pending_frame: int = -1
var _time: float = 0.0


func _init() -> void:
	name = "Pointers"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


## Ein Zombie an dieser Stelle schlägt gerade nach dem Spieler. Ob der Schlag Schaden macht, sagt
## erst confirm_strike im selben Physik-Schritt.
func note_strike(spot: Vector3) -> void:
	_pending = spot
	_pending_frame = Engine.get_physics_frames()


## Der Spieler hat Schaden genommen: Der gemerkte Schlag dieses Physik-Schritts wird zum Bogen.
## Ohne gemerkten Schlag (Schaden aus anderer Quelle) passiert nichts.
func confirm_strike() -> void:
	if _pending_frame != Engine.get_physics_frames():
		return
	_pending_frame = -1
	add_hit(_pending)


## Zeigt einen Bogen in Richtung dieser Stelle. Ein Schlag aus fast derselben Richtung wie ein
## stehender Bogen frischt diesen auf, statt einen zweiten zu zeichnen.
func add_hit(spot: Vector3) -> void:
	var view: Dictionary = _view()
	if not view.is_empty():
		var angle: float = _angle_to(view, spot)
		for hit: Dictionary in _hits:
			if absf(angle_difference(angle, _angle_to(view, hit["position"] as Vector3))) <= HIT_MERGE_ANGLE:
				hit["position"] = spot
				hit["left"] = HIT_TIME
				_wake()
				return
	_hits.append({"position": spot, "left": HIT_TIME})
	while _hits.size() > HIT_MAX:
		_hits.pop_front()
	_wake()


## Wie viele Bögen stehen gerade?
func hit_count() -> int:
	return _hits.size()


## Übrige Zombies der Welle. -1 (oder 0) blendet die Marken aus.
func set_zombies_left(left: int) -> void:
	zombies_left = left
	_wake()


## Sollen die letzten Zombies markiert werden?
func marks_wanted() -> bool:
	return zombies_left >= 1 and zombies_left <= LAST_ZOMBIES


## Löscht alle Bögen und Marken (neuer Lauf, Tod des Spielers).
func clear() -> void:
	_hits.clear()
	_pending_frame = -1
	zombies_left = -1
	set_process(false)
	queue_redraw()


## Winkel einer Stelle zur Blickrichtung (Bogenmaß): 0 = genau vorn, positiv = rechts,
## PI = genau hinten. forward und right sind die waagerechten Achsen des Blicks.
static func ring_angle(origin: Vector3, forward: Vector3, right: Vector3, target: Vector3) -> float:
	var offset: Vector3 = target - origin
	offset.y = 0.0
	if offset.length_squared() < 0.0001:
		return 0.0
	return atan2(offset.dot(right), offset.dot(forward))


## Punkt auf dem Oval am Bildrand für diesen Winkel (0 = oben, positiv = rechts herum).
static func edge_point(angle: float, area: Vector2, margin: float) -> Vector2:
	var half: Vector2 = area * 0.5
	return half + Vector2(sin(angle) * maxf(half.x - margin, 1.0), -cos(angle) * maxf(half.y - margin, 1.0))


## Die Rand-Pfeile, die gerade gezeichnet würden: je lebendem Zombie außerhalb des Bilds sein
## Winkel (siehe ring_angle). Leer, solange keine Marken gewünscht sind oder die Sicht fehlt.
func edge_angles() -> Array[float]:
	var angles: Array[float] = []
	var view: Dictionary = _view()
	if view.is_empty() or not marks_wanted():
		return angles
	for zombie: Node3D in _live_zombies():
		if not _on_screen(zombie):
			angles.append(_angle_to(view, zombie.global_position))
	return angles


func _process(delta: float) -> void:
	_time += delta
	for index: int in range(_hits.size() - 1, -1, -1):
		var hit: Dictionary = _hits[index]
		hit["left"] = float(hit["left"]) - delta
		if float(hit["left"]) <= 0.0:
			_hits.remove_at(index)
	if _hits.is_empty() and not marks_wanted():
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var view: Dictionary = _view()
	if view.is_empty():
		return
	var middle: Vector2 = size * 0.5
	for hit: Dictionary in _hits:
		var strength: float = clampf(float(hit["left"]) / HIT_TIME, 0.0, 1.0)
		# Erst voll, im letzten Drittel ausblenden.
		var alpha: float = minf(1.0, strength * 3.0)
		var angle: float = _angle_to(view, hit["position"] as Vector3) - PI * 0.5
		var grow: float = 1.0 + (1.0 - strength) * 0.08
		draw_arc(middle, HIT_RADIUS * grow, angle - HIT_HALF_SPAN, angle + HIT_HALF_SPAN, 18, Color(COL_INK, alpha * 0.9), HIT_WIDTH + 5.0)
		draw_arc(middle, HIT_RADIUS * grow, angle - HIT_HALF_SPAN + 0.02, angle + HIT_HALF_SPAN - 0.02, 18, Color(COL_HIT, alpha), HIT_WIDTH)
	if not marks_wanted():
		return
	var pulse: float = 0.88 + 0.12 * sin(_time * 6.0)
	for zombie: Node3D in _live_zombies():
		if _on_screen(zombie):
			_draw_head_mark(_head_point(zombie), pulse)
		else:
			_draw_edge_arrow(_angle_to(view, zombie.global_position), pulse)


## Winkel nach unten über dem Kopf eines Zombies im Bild.
func _draw_head_mark(point: Vector2, pulse: float) -> void:
	var tip: Vector2 = point - Vector2(0.0, HEAD_MARK_GAP)
	var half: float = HEAD_MARK_SIZE
	var shape: PackedVector2Array = PackedVector2Array([tip, tip + Vector2(-half, -half * 1.3), tip + Vector2(half, -half * 1.3)])
	_draw_shape(shape, Color(COL_MARK, pulse))


## Pfeil am Bildrand, der vom Bild weg in Richtung des Zombies zeigt.
func _draw_edge_arrow(angle: float, pulse: float) -> void:
	var at: Vector2 = edge_point(angle, size, EDGE_MARGIN)
	var out: Vector2 = Vector2(sin(angle), -cos(angle))
	var side: Vector2 = Vector2(-out.y, out.x)
	var shape: PackedVector2Array = PackedVector2Array([
		at + out * ARROW_SIZE, at - out * ARROW_SIZE * 0.7 + side * ARROW_SIZE * 0.85,
		at - out * ARROW_SIZE * 0.25, at - out * ARROW_SIZE * 0.7 - side * ARROW_SIZE * 0.85,
	])
	_draw_shape(shape, Color(COL_MARK, pulse))


## Eine gefüllte Fläche mit dunklem Rand.
func _draw_shape(shape: PackedVector2Array, color: Color) -> void:
	draw_colored_polygon(shape, color)
	var outline: PackedVector2Array = shape.duplicate()
	outline.append(shape[0])
	draw_polyline(outline, Color(COL_INK, color.a), 3.0, true)


func _wake() -> void:
	set_process(true)
	queue_redraw()


## Sicht des Spielers: Ort und waagerechte Achsen. Leer ohne Kamera.
func _view() -> Dictionary:
	if not view_override.is_empty():
		return view_override
	var camera: Camera3D = _camera()
	if camera == null:
		return {}
	var basis: Basis = camera.global_transform.basis
	var forward: Vector3 = Vector3(-basis.z.x, 0.0, -basis.z.z)
	if forward.length_squared() < 0.0001:
		# Blick senkrecht nach oben oder unten: Die Oberkante des Bilds zeigt nach vorn.
		forward = Vector3(basis.y.x, 0.0, basis.y.z)
	forward = forward.normalized()
	return {"origin": camera.global_position, "forward": forward, "right": Vector3(-forward.z, 0.0, forward.x)}


func _angle_to(view: Dictionary, target: Vector3) -> float:
	return ring_angle(view["origin"] as Vector3, view["forward"] as Vector3, view["right"] as Vector3, target)


func _camera() -> Camera3D:
	if not is_inside_tree():
		return null
	return get_viewport().get_camera_3d()


## Lebende Zombies im Baum (ohne die, die gerade sterben).
func _live_zombies() -> Array[Node3D]:
	var live: Array[Node3D] = []
	if not is_inside_tree():
		return live
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie: Node3D = node as Node3D
		if zombie != null and not zombie.is_queued_for_deletion() and not bool(zombie.get("is_dead")):
			live.append(zombie)
	return live


## Liegt der Kopf des Zombies sichtbar im Bild (vor der Kamera und nicht am Rand)?
func _on_screen(zombie: Node3D) -> bool:
	var camera: Camera3D = _camera()
	if camera == null or not view_override.is_empty():
		return false
	var head: Vector3 = _head_position(zombie)
	if camera.is_position_behind(head):
		return false
	return Rect2(Vector2.ZERO, size).grow(-SCREEN_INSET).has_point(_to_local(camera.unproject_position(head)))


func _head_point(zombie: Node3D) -> Vector2:
	return _to_local(_camera().unproject_position(_head_position(zombie)))


func _head_position(zombie: Node3D) -> Vector3:
	var height: float = Balance.ZOMBIE_HEIGHT
	var own: Variant = zombie.get("body_height")
	if own is float:
		height = float(own)
	return zombie.global_position + Vector3(0.0, height + HEAD_MARK_LIFT, 0.0)


## Punkt aus dem Viewport in die Fläche dieser Anzeige.
func _to_local(point: Vector2) -> Vector2:
	return get_global_transform().affine_inverse() * point
