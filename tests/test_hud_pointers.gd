extends SceneTree
## Tests für die Richtungsanzeigen des HUD (scripts/ui/hud_pointers.gd, Abschnitt 31):
## Winkel und Randpunkte, der Weg eines Schlags vom Zombie bis zum Bogen, das Zusammenlegen
## und Verfallen der Bögen, die Marken der letzten Zombies und die Anbindung ans HUD.
##
## Läuft headless: Statt der Kamera bekommt die Anzeige eine feste Sicht (view_override).

const Pointers := preload("res://scripts/ui/hud_pointers.gd")

## Sicht der Tests: Der Spieler steht im Ursprung und blickt nach -Z (rechts ist +X).
const VIEW: Dictionary = {"origin": Vector3.ZERO, "forward": Vector3(0.0, 0.0, -1.0), "right": Vector3(1.0, 0.0, 0.0)}


## Ein Zombie für die Marken: steht in der Gruppe und kennt is_dead.
class FakeZombie:
	extends Node3D

	var is_dead: bool = false
	var body_height: float = 1.8

	func _ready() -> void:
		add_to_group("zombies")


var _failures: int = 0
var _checks: int = 0
var _game: Node
var _events: Node


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	_game = root.get_node_or_null("Game")
	_events = root.get_node_or_null("Events")
	_check(_game != null and _events != null, "Die Autoloads Game und Events hängen im Baum.")
	_test_angles()
	await _test_strikes()
	_test_hits()
	await _test_marks()
	if _game != null and _events != null:
		await _test_hud()
		await _test_zombie_strike()
	await process_frame
	if _failures == 0:
		print("Alle %d Prüfungen für die Richtungsanzeigen bestanden." % _checks)
	else:
		printerr("%d von %d Prüfungen für die Richtungsanzeigen fehlgeschlagen." % [_failures, _checks])
	quit(1 if _failures > 0 else 0)


# --- Helfer ---------------------------------------------------------------------------

func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		printerr("FEHLER: " + message)


func _near(a: float, b: float, tolerance: float = 0.001) -> bool:
	return absf(a - b) <= tolerance


func _new_pointers() -> Control:
	var pointers: Control = Pointers.new()
	pointers.size = Vector2(1280.0, 720.0)
	pointers.set("view_override", VIEW)
	root.add_child(pointers)
	return pointers


func _angle(target: Vector3) -> float:
	return Pointers.ring_angle(VIEW["origin"] as Vector3, VIEW["forward"] as Vector3, VIEW["right"] as Vector3, target)


# --- Winkel und Randpunkte ------------------------------------------------------------

func _test_angles() -> void:
	_check(_near(_angle(Vector3(0.0, 0.0, -5.0)), 0.0), "Genau vorn: Winkel 0.")
	_check(_near(_angle(Vector3(5.0, 0.0, 0.0)), PI * 0.5), "Genau rechts: Winkel +90 Grad.")
	_check(_near(_angle(Vector3(-5.0, 0.0, 0.0)), -PI * 0.5), "Genau links: Winkel -90 Grad.")
	_check(_near(absf(_angle(Vector3(0.0, 0.0, 5.0))), PI), "Genau hinten: Winkel 180 Grad.")
	_check(_near(_angle(Vector3(3.0, 9.0, -3.0)), PI * 0.25), "Die Höhe zählt nicht: schräg rechts vorn bleibt 45 Grad.")
	_check(_near(_angle(Vector3.ZERO), 0.0), "Am eigenen Ort: Winkel 0 statt eines Fehlers.")
	var area: Vector2 = Vector2(1280.0, 720.0)
	var margin: float = 50.0
	_check(Pointers.edge_point(0.0, area, margin).is_equal_approx(Vector2(640.0, 50.0)), "Winkel 0 liegt oben in der Mitte.")
	_check(Pointers.edge_point(PI * 0.5, area, margin).is_equal_approx(Vector2(1230.0, 360.0)), "Winkel +90 Grad liegt am rechten Rand.")
	_check(Pointers.edge_point(-PI * 0.5, area, margin).is_equal_approx(Vector2(50.0, 360.0)), "Winkel -90 Grad liegt am linken Rand.")
	_check(Pointers.edge_point(PI, area, margin).is_equal_approx(Vector2(640.0, 670.0)), "Winkel 180 Grad liegt unten in der Mitte.")
	var inside: bool = true
	for step: int in 36:
		if not Rect2(Vector2.ZERO, area).grow(-margin + 0.5).has_point(Pointers.edge_point(float(step) * TAU / 36.0, area, margin)):
			inside = false
	_check(inside, "Jeder Randpunkt liegt mit Abstand im Bild.")


# --- Schlag: gemerkt, bestätigt, verworfen -------------------------------------------

func _test_strikes() -> void:
	var pointers: Control = _new_pointers()
	pointers.call("confirm_strike")
	_check(int(pointers.call("hit_count")) == 0, "Schaden ohne gemerkten Schlag gibt keinen Bogen.")
	pointers.call("note_strike", Vector3(0.0, 0.0, 4.0))
	_check(int(pointers.call("hit_count")) == 0, "Der gemerkte Schlag allein gibt noch keinen Bogen.")
	pointers.call("confirm_strike")
	_check(int(pointers.call("hit_count")) == 1, "Schlag und Schaden im selben Schritt: ein Bogen.")
	pointers.call("confirm_strike")
	_check(int(pointers.call("hit_count")) == 1, "Derselbe Schlag zählt nur einmal.")
	# Ein abgewehrter Schlag (kein Schaden) verfällt mit dem Physik-Schritt.
	pointers.call("clear")
	pointers.call("note_strike", Vector3(4.0, 0.0, 0.0))
	await physics_frame
	await physics_frame
	pointers.call("confirm_strike")
	_check(int(pointers.call("hit_count")) == 0, "Ein Schlag aus einem früheren Schritt gehört nicht zu späterem Schaden.")
	pointers.queue_free()


# --- Bögen: zusammenlegen, begrenzen, verfallen --------------------------------------

func _test_hits() -> void:
	var pointers: Control = _new_pointers()
	pointers.call("add_hit", Vector3(0.0, 0.0, 5.0))
	pointers.call("add_hit", Vector3(0.3, 0.0, 6.0))
	_check(int(pointers.call("hit_count")) == 1, "Zwei Schläge aus fast derselben Richtung teilen sich einen Bogen.")
	pointers.call("add_hit", Vector3(0.0, 0.0, -5.0))
	_check(int(pointers.call("hit_count")) == 2, "Ein Schlag von der anderen Seite bekommt seinen eigenen Bogen.")
	var limit: int = int(Pointers.HIT_MAX)
	for step: int in 8:
		var angle: float = float(step) * TAU / 8.0 + 0.2
		pointers.call("add_hit", Vector3(sin(angle), 0.0, -cos(angle)) * 6.0)
	_check(int(pointers.call("hit_count")) == limit, "Es stehen höchstens %d Bögen, waren %d." % [limit, int(pointers.call("hit_count"))])
	_check(pointers.is_processing(), "Solange Bögen stehen, läuft die Anzeige.")
	pointers.call("_process", float(Pointers.HIT_TIME) * 0.5)
	_check(int(pointers.call("hit_count")) == limit, "Nach der halben Zeit stehen die Bögen noch.")
	pointers.call("_process", float(Pointers.HIT_TIME) * 0.6)
	_check(int(pointers.call("hit_count")) == 0 and not pointers.is_processing(), "Nach Ablauf sind die Bögen weg und die Anzeige ruht.")
	# Ohne Sicht (keine Kamera, wie headless): Der Bogen wird gemerkt, nichts wirft einen Fehler.
	pointers.set("view_override", {})
	pointers.call("add_hit", Vector3(1.0, 0.0, 1.0))
	_check(int(pointers.call("hit_count")) == 1 and (pointers.call("edge_angles") as Array).is_empty(), "Ohne Kamera wird der Bogen gemerkt und nichts gezeichnet.")
	pointers.call("clear")
	_check(int(pointers.call("hit_count")) == 0 and int(pointers.get("zombies_left")) == -1 and not pointers.is_processing(), "clear() leert die Anzeige.")
	pointers.queue_free()


# --- Marken der letzten Zombies -------------------------------------------------------

func _test_marks() -> void:
	var pointers: Control = _new_pointers()
	var last: int = int(Pointers.LAST_ZOMBIES)
	for left: int in [-1, 0, last + 1, 40]:
		pointers.call("set_zombies_left", left)
		_check(not bool(pointers.call("marks_wanted")), "Bei %d übrigen Zombies gibt es keine Marken." % left)
	for left: int in range(1, last + 1):
		pointers.call("set_zombies_left", left)
		_check(bool(pointers.call("marks_wanted")), "Bei %d übrigen Zombies gibt es Marken." % left)
	var spots: Array[Vector3] = [Vector3(6.0, 0.0, 0.0), Vector3(0.0, 0.0, 8.0), Vector3(-3.0, 0.0, -3.0)]
	var zombies: Array[FakeZombie] = []
	for spot: Vector3 in spots:
		var zombie: FakeZombie = FakeZombie.new()
		root.add_child(zombie)
		zombie.global_position = spot
		zombies.append(zombie)
	pointers.call("set_zombies_left", last)
	var angles: Array = pointers.call("edge_angles")
	_check(angles.size() == 3, "Drei lebende Zombies: drei Pfeile, waren %d." % angles.size())
	if angles.size() == 3:
		_check(_near(float(angles[0]), PI * 0.5) and _near(absf(float(angles[1])), PI) and _near(float(angles[2]), -PI * 0.25),
			"Die Pfeile zeigen nach rechts, nach hinten und schräg links vorn, waren %s." % str(angles))
	zombies[1].is_dead = true
	_check((pointers.call("edge_angles") as Array).size() == 2, "Ein sterbender Zombie bekommt keinen Pfeil mehr.")
	pointers.call("set_zombies_left", last + 1)
	_check((pointers.call("edge_angles") as Array).is_empty(), "Sind mehr Zombies übrig, gibt es keine Pfeile.")
	# Zeichnen mit Marken und Bogen läuft ohne Fehler durch.
	pointers.call("set_zombies_left", 2)
	pointers.call("add_hit", Vector3(0.0, 0.0, 5.0))
	pointers.queue_redraw()
	await process_frame
	await process_frame
	_check(pointers.is_processing(), "Mit Marken läuft die Anzeige weiter (die Marken pulsieren).")
	for zombie: FakeZombie in zombies:
		zombie.queue_free()
	pointers.queue_free()
	await process_frame


# --- Anbindung ans HUD ----------------------------------------------------------------

func _test_hud() -> void:
	_game.set("player", null)
	var hud: Node = (load("res://scripts/ui/hud.gd") as GDScript).new() as Node
	root.add_child(hud)
	await process_frame
	var pointers: Control = hud.get("pointers") as Control
	_check(pointers != null and pointers.get_script() == Pointers, "Das HUD hat die Richtungsanzeigen (pointers).")
	if pointers == null:
		hud.queue_free()
		return
	pointers.set("view_override", VIEW)
	_check(pointers.get_index() < (hud.get("hit_marker") as Control).get_parent().get_index(), "Die Anzeigen liegen unter Fadenkreuz und Treffermarker.")
	_events.emit_signal("player_damaged", 10.0)
	_check(int(pointers.call("hit_count")) == 0, "HUD: Schaden ohne Schlag (andere Quelle) gibt keinen Bogen.")
	_events.emit_signal("player_struck", Vector3(0.0, 0.0, 3.0))
	_events.emit_signal("player_damaged", 10.0)
	_check(int(pointers.call("hit_count")) == 1, "HUD: player_struck und player_damaged zusammen geben einen Bogen.")
	_events.emit_signal("wave_started", 2, 12)
	_check(not bool(pointers.call("marks_wanted")), "HUD: Zu Beginn einer Welle mit 12 Zombies gibt es keine Marken.")
	_events.emit_signal("zombies_left_changed", 3)
	_check(bool(pointers.call("marks_wanted")), "HUD: Bei drei übrigen Zombies erscheinen die Marken.")
	_events.emit_signal("wave_cleared", 2)
	_check(not bool(pointers.call("marks_wanted")), "HUD: Nach der Welle sind die Marken weg.")
	_events.emit_signal("zombies_left_changed", 1)
	_events.emit_signal("game_over", {})
	_check(int(pointers.call("hit_count")) == 0 and not bool(pointers.call("marks_wanted")), "HUD: Beim Game Over ist die Anzeige leer.")
	_events.emit_signal("player_struck", Vector3(0.0, 0.0, 3.0))
	_events.emit_signal("player_damaged", 10.0)
	_events.emit_signal("run_started")
	_check(int(pointers.call("hit_count")) == 0, "HUD: Ein neuer Lauf beginnt ohne Bögen.")
	hud.queue_free()
	(load("res://scripts/ui/hud.gd") as GDScript).call("clear_font_cache")
	await process_frame


# --- Der Zombie meldet seinen Schlag --------------------------------------------------

## Der Schlag steht im Quelltext direkt vor dem Schaden: So gehört player_struck sicher zum
## folgenden player_damaged desselben Schritts.
func _test_zombie_strike() -> void:
	var source: String = FileAccess.get_file_as_string("res://scripts/game/zombies/zombie.gd")
	var strike: int = source.find("Events.player_struck.emit(global_position)")
	var damage: int = source.find("target.call(\"take_damage\", attack_damage)")
	_check(strike != -1 and damage != -1 and strike < damage and damage - strike < 120,
		"zombie.gd meldet player_struck unmittelbar vor take_damage.")
	_check(_events.has_signal("player_struck"), "Events kennt player_struck.")
	await process_frame
