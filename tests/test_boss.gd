extends SceneTree
## Tests für den Boss „Der Einheizer“ (Abschnitt 36): Maße und Figur, Druckwelle, Verstärkung,
## schwache Wirkung von Rückstoß, Kälte und Brand, Boss-Welle, Belohnung und Lebensbalken.
## Baut eine eigene kleine Welt (Boden, Spawnpunkte, Ersatz-Spieler). Zeit treibt der Test selbst
## an, indem er _physics_process bzw. _process mit festen Schritten aufruft.

const Balance := preload("res://scripts/core/balance.gd")
const WavePlan := preload("res://scripts/core/wave_plan.gd")

const BOSS_PATH: String = "res://scripts/game/zombies/boss.gd"
const SPAWNER_PATH: String = "res://scripts/game/zombies/zombie_spawner.gd"
const WAVE_MANAGER_PATH: String = "res://scripts/game/zombies/wave_manager.gd"
const DROPPER_PATH: String = "res://scripts/game/upgrades/chest_dropper.gd"
const LOOK_PATH: String = "res://scripts/game/zombies/zombie_look.gd"
const LEVEL_PATH: String = "res://scripts/game/level/level_builder.gd"
const HUD_PATH: String = "res://scripts/ui/hud.gd"
const STEP: float = 1.0 / 60.0
const CORNER_LIMIT: int = 10000


## Ersatz-Spieler: merkt sich Schläge und kann „in der Luft“ sein.
class FakePlayer:
	extends Node3D
	var is_dead: bool = false
	var grounded: bool = true
	var hits: Array[float] = []

	func take_damage(amount: float) -> void:
		hits.append(amount)

	func heal(_amount: float) -> void:
		pass

	func is_on_floor() -> bool:
		return grounded


var _failures: int = 0
var _checks: int = 0
var _game: Node
var _events: Node
var _world: Node3D
var _zombies_root: Node3D
var _chests_root: Node3D
var _player: FakePlayer
var _spawner: Node
var _waves: Node

var _summoned: Array[int] = []
var _stomps: Array[bool] = []
var _chests: Array[Node3D] = []
var _banners: Array[String] = []
var _cleared: Array[int] = []


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	_game = root.get_node_or_null("Game")
	_events = root.get_node_or_null("Events")
	_check(_game != null and _events != null, "Autoloads Game und Events hängen im Baum.")
	if _game != null and _events != null:
		_build_world()
		_events.connect("boss_summoned", func(count: int) -> void: _summoned.append(count))
		_events.connect("boss_stomped", func(_at: Vector3, _radius: float, hit: bool) -> void: _stomps.append(hit))
		_events.connect("chest_dropped", func(chest: Node3D) -> void: _chests.append(chest))
		_events.connect("banner", func(text: String) -> void: _banners.append(text))
		_events.connect("wave_cleared", func(wave: int) -> void: _cleared.append(wave))
		await physics_frame
		await physics_frame
		_game.call("start_run", 21)
		_game.set("player", _player)
		_test_shape_and_look()
		_test_weak_effects()
		await _test_stomp()
		await _test_summon()
		_test_wave_and_reward()
		_test_navigation_fit()
		await _test_health_bar()
	if _failures == 0:
		print("Alle Boss-Tests bestanden (%d Prüfungen)." % _checks)
	else:
		printerr("%d von %d Boss-Prüfungen fehlgeschlagen." % [_failures, _checks])
	quit(1 if _failures > 0 else 0)


func _test_shape_and_look() -> void:
	var boss: CharacterBody3D = _make_boss(5, Vector3(0.0, 0.0, 0.0))
	_check(String(boss.get("zombie_type")) == "boss", "Der Boss hat den Typ boss.")
	_check_near(float(boss.get("max_hp")), 2000.0 * 1.48, "Leben Boss Welle 5.")
	_check_near(float(boss.get("body_height")), Balance.ZOMBIE_HEIGHT * 1.6, "Der Boss ist 1,6-mal so hoch.")
	_check_near(float(boss.get("body_radius")), Balance.BOSS_BODY_RADIUS, "Die Kapsel ist schmal genug für die Türen.")
	_check(boss.get_node_or_null("Glow") is OmniLight3D and boss.get_node_or_null("HealthBar") == null,
			"Der Boss leuchtet und hat keinen Balken über dem Kopf.")
	var body: Node3D = boss.call("get_body")
	_check(int(body.call("get_mesh_count")) == 11, "Der Körper besteht aus elf Netzen.")
	_check(int(boss.call("get_mesh_count")) <= 15, "Höchstens 15 Netze (sind %d)." % int(boss.call("get_mesh_count")))
	for i: int in 8:
		boss.call("_process", 0.25)
	var head: Node3D = body.call("get_head")
	var expected: Vector3 = boss.call("get_head_position")
	_check(head.global_position.distance_to(expected) < 0.2,
			"Der sichtbare Kopf sitzt in der Trefferzone (Abstand %.2f m)." % head.global_position.distance_to(expected))
	var look: GDScript = load(LOOK_PATH) as GDScript
	var metrics: Dictionary = look.call("get_metrics", "boss")
	var sole: float = -(float(metrics["shin"]) + float(metrics["ankle"]) * 1.15) * float(look.call("type_height", "boss"))
	for variant: int in int(look.get("VARIANT_COUNT")):
		var meshes: Dictionary = look.call("get_look", "boss", variant)
		var corners: int = 0
		var whole: bool = meshes.size() == 11
		for key: String in meshes:
			var mesh: ArrayMesh = meshes[key]
			var points: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			whole = whole and mesh.get_surface_count() == 1
			corners += points.size()
		_check(whole, "Variante %d: elf Netze mit je einer Fläche." % variant)
		_check(corners < CORNER_LIMIT, "Variante %d: höchstens %d Ecken (sind %d)." % [variant, CORNER_LIMIT, corners])
		for key: String in ["shin_l", "shin_r"]:
			var lowest: float = (meshes[key] as ArrayMesh).get_aabb().position.y
			_check(lowest >= sole, "Variante %d: %s ragt nicht unter die Sohle (%.3f, Grenze %.3f)." % [variant, key, lowest, sole])
	_check((look.call("get_look", "boss", 0) as Dictionary)["torso"] != (look.call("get_look", "elite", 0) as Dictionary)["torso"],
			"Der Boss hat einen eigenen Rumpf.")
	boss.call("despawn")


func _test_weak_effects() -> void:
	var boss: CharacterBody3D = _make_boss(5, Vector3(0.0, 0.0, 0.0))
	boss.call("apply_knockback", Vector3(10.0, 0.0, 0.0))
	_check_near((boss.get("_knockback") as Vector3).length(), 10.0 * Balance.BOSS_KNOCKBACK_FACTOR, "Rückstoß wirkt nur schwach.")
	boss.call("apply_slow", 0.5, 3.0)
	_check_near(float(boss.call("get_speed_factor")), 1.0 - 0.5 * Balance.SLOW_BOSS_FACTOR, "Verlangsamung wirkt nur schwach.")
	_check_near(float(boss.call("get_burn_dps", 0.12)), 0.12 * float(boss.get("max_hp")) * Balance.BURN_BOSS_FACTOR,
			"Brand wirkt nur schwach.")
	boss.call("despawn")


func _test_stomp() -> void:
	_player.global_position = Vector3(3.0, 0.0, 0.0)
	var boss: CharacterBody3D = _make_boss(5, Vector3(0.0, 0.0, 0.0))
	await _land(boss)
	_check(not bool(boss.call("is_stomping")), "Gleich nach dem Erscheinen kommt keine Druckwelle.")
	var started: bool = _step_until_stomp(boss, 6.0)
	_check(started, "Steht der Spieler nah, holt der Boss zur Druckwelle aus.")
	var ring: Node3D = boss.get_node_or_null("StompRing") as Node3D
	_check(ring != null and ring.visible, "Beim Ausholen liegt ein Ring am Boden.")
	_check(ring != null and is_equal_approx(ring.scale.x, Balance.BOSS_STOMP_RADIUS), "Der Ring zeigt den ganzen Umkreis.")
	for part: Node in ring.get_children():
		_check(_faces_up((part as MeshInstance3D).mesh as ArrayMesh), "%s des Rings ist von oben zu sehen." % part.name)
	_player.hits.clear()
	var before: Vector3 = boss.global_position
	_step(boss, Balance.BOSS_STOMP_WINDUP * 0.8)
	_check(_player.hits.is_empty(), "Während des Ausholens passiert noch nichts.")
	_check(Vector2(boss.global_position.x - before.x, boss.global_position.z - before.z).length() < 0.05, "Beim Ausholen steht er.")
	_stomps.clear()
	_step(boss, Balance.BOSS_STOMP_WINDUP * 0.3)
	_check(_stomps == [true], "Die Druckwelle schlägt einmal ein und trifft.")
	_check(_player.hits.size() == 1 and is_equal_approx(_player.hits[0], Balance.BOSS_STOMP_DAMAGE),
			"Sie macht %d Schaden (Schläge: %s)." % [int(Balance.BOSS_STOMP_DAMAGE), str(_player.hits)])
	_check(not ring.visible, "Danach ist der Ring weg.")
	_stomps.clear()
	_step(boss, Balance.BOSS_STOMP_COOLDOWN * 0.7)
	_check(_stomps.is_empty() and not bool(boss.call("is_stomping")), "Danach macht er eine Pause.")

	# Weglaufen weicht aus.
	_player.global_position = boss.global_position + Vector3(3.0, 0.0, 0.0)
	_check(_step_until_stomp(boss, Balance.BOSS_STOMP_COOLDOWN), "Nach der Pause holt er wieder aus.")
	_player.global_position = boss.global_position + Vector3(Balance.BOSS_STOMP_RADIUS + 0.5, 0.0, 0.0)
	_player.hits.clear()
	_stomps.clear()
	_step(boss, Balance.BOSS_STOMP_WINDUP + 0.1)
	_check(_stomps == [false] and _player.hits.is_empty(), "Außerhalb des Rings trifft sie nicht.")

	# Springen weicht aus.
	_step(boss, Balance.BOSS_STOMP_COOLDOWN)
	_player.global_position = boss.global_position + Vector3(3.0, 0.0, 0.0)
	_check(_step_until_stomp(boss, Balance.BOSS_STOMP_COOLDOWN), "Er holt ein drittes Mal aus.")
	_player.grounded = false
	_player.hits.clear()
	_stomps.clear()
	_step(boss, Balance.BOSS_STOMP_WINDUP + 0.1)
	_check(_stomps == [false] and _player.hits.is_empty(), "Wer in der Luft ist, wird nicht getroffen.")
	_player.grounded = true
	boss.call("despawn")

	# Weit weg holt er nicht aus.
	_player.global_position = Vector3(20.0, 0.0, 0.0)
	var far: CharacterBody3D = _make_boss(5, Vector3(-10.0, 0.0, 0.0))
	await _land(far)
	_check(not _step_until_stomp(far, 4.0), "Ist der Spieler weit weg, gibt es keine Druckwelle.")
	far.call("despawn")


func _test_summon() -> void:
	_player.global_position = Vector3(30.0, 0.0, 0.0)
	var boss: CharacterBody3D = _make_boss(5, Vector3(0.0, 0.0, 0.0))
	await _land(boss)
	var max_hp: float = float(boss.get("max_hp"))
	_summoned.clear()
	boss.call("take_damage", max_hp * 0.3, {"source": "bullet"})
	_step(boss, 0.1)
	_check(_summoned.is_empty(), "Bei 70 % ruft er noch niemanden.")
	boss.call("take_damage", max_hp * 0.1, {"source": "bullet"})
	_step(boss, 0.2)
	_check(_summoned == [4], "Unter 66 %% ruft er einmal vier Sprinter (%s)." % str(_summoned))
	boss.call("take_damage", max_hp * 0.4, {"source": "bullet"})
	_step(boss, 0.2)
	_check(_summoned == [4, 4], "Unter 33 %% ruft er noch einmal (%s)." % str(_summoned))
	boss.call("take_damage", max_hp * 0.1, {"source": "bullet"})
	_step(boss, 0.2)
	_check(_summoned.size() == 2, "Mehr als zweimal ruft er nicht.")
	boss.call("despawn")


## Boss-Welle mit Spawner und WaveManager: Reihenfolge, Verstärkung, Rettung, Kiste und Punkte.
func _test_wave_and_reward() -> void:
	var dropper: Node = (load(DROPPER_PATH) as GDScript).new()
	dropper.set("chest_parent", _chests_root)
	_world.add_child(dropper)
	_player.global_position = Vector3(0.0, 0.0, 30.0)
	_banners.clear()
	_waves.call("start_wave", 5)
	_check(int(_waves.get("zombies_left")) == 14, "Welle 5: 13 Zombies und der Boss.")
	_check(not _banners.is_empty() and _banners[-1].contains("Einheizer"), "Das Banner kündigt den Einheizer an.")
	for i: int in 80:
		_waves.call("_process", 0.5)
	var boss: Node3D = null
	for node: Node in get_nodes_in_group("zombies"):
		if String(node.get("zombie_type")) == "boss":
			boss = node as Node3D
	_check(boss != null, "Der Boss ist erschienen.")
	if boss == null:
		return
	_check(_banners.any(func(text: String) -> bool: return text.contains("auf die Bühne")), "Sein Erscheinen wird gemeldet.")

	var left: int = int(_waves.get("zombies_left"))
	_events.emit_signal("boss_summoned", 4)
	_check(int(_waves.get("zombies_left")) == left + 4, "Die Verstärkung zählt zur Welle.")
	_check(int(_waves.call("get_queued_count")) >= 4, "Sie wartet auf das Erscheinen.")
	for i: int in 20:
		_waves.call("_process", 0.5)

	# Hängt der Boss fest, wird er versetzt, aber nie entfernt.
	for i: int in 6:
		var tracked: Array = _waves.get("_tracked")
		for index: int in tracked.size():
			if tracked[index]["zombie"] == boss:
				_waves.call("_rescue", index)
				break
	_check(is_instance_valid(boss) and not bool(boss.get("is_dead")), "Auch nach vielen Rettungen lebt der Boss.")

	_chests.clear()
	_cleared.clear()
	var points: int = int(_game.get("points"))
	boss.call("take_damage", float(boss.get("max_hp")) * 10.0, {"source": "bullet"})
	_check(int(_game.get("points")) - points == Balance.POINTS_BOSS_KILL + Balance.POINTS_BULLET_HIT,
			"Der Boss bringt %d Punkte (und die für den Treffer), waren %d." % [Balance.POINTS_BOSS_KILL, int(_game.get("points")) - points])
	_check(_chests.size() == 1 and int(_chests[0].get("rarity")) == Balance.RARITY_GOLD, "Er lässt sicher eine Gold-Kiste fallen.")

	# Der Rest der Welle: Sie endet, wenn alle erledigt sind.
	for round_index: int in 60:
		for node: Node in get_nodes_in_group("zombies"):
			node.call("take_damage", float(node.get("max_hp")) * 10.0, {"source": "bullet"})
		_waves.call("_process", 0.5)
		if not _cleared.is_empty():
			break
	_check(_cleared == [5], "Die Boss-Welle endet (%s)." % str(_cleared))
	dropper.queue_free()


## Das Navigationsnetz richtet sich weiter nach der Elite: Der Boss passt hinein und durch die Türen.
func _test_navigation_fit() -> void:
	var level: RefCounted = (load(LEVEL_PATH) as GDScript).new()
	var nav: NavigationMesh = level.call("_make_navigation_mesh")
	var door: float = float((load(LEVEL_PATH) as GDScript).get_script_constant_map()["DOOR_HEIGHT"])
	_check(nav.agent_height < door, "Das Netz passt durch die Türen (%.2f von %.2f m)." % [nav.agent_height, door])
	_check(Balance.BOSS_BODY_RADIUS <= nav.agent_radius, "Die Kapsel des Bosses ist nicht breiter als das Netz.")
	_check(Balance.ZOMBIE_HEIGHT * 1.6 < door, "Der Boss ist niedriger als die Türen.")


func _test_health_bar() -> void:
	var hud: CanvasLayer = (load(HUD_PATH) as GDScript).new()
	root.add_child(hud)
	await process_frame
	var box: Control = hud.get("boss_box")
	_check(box != null and not box.visible, "Ohne Boss gibt es keinen Balken.")
	var boss: CharacterBody3D = _make_boss(5, Vector3(0.0, 0.0, 0.0))
	_events.emit_signal("zombie_spawned", boss)
	_check(box.visible, "Mit dem Boss erscheint der Balken.")
	_check(String((hud.get("boss_label") as Label).text).contains("EINHEIZER"), "Er trägt seinen Namen.")
	boss.call("take_damage", float(boss.get("max_hp")) * 0.25, {"source": "bullet"})
	hud.call("_process", 0.1)
	_check_near(float((hud.get("boss_bar") as Control).get("ratio")), 0.75, "Der Balken zeigt das Leben.")
	boss.call("take_damage", float(boss.get("max_hp")) * 10.0, {"source": "bullet"})
	hud.call("_process", 0.1)
	_check(not box.visible, "Mit dem Tod verschwindet der Balken.")
	hud.queue_free()


# --- Hilfen -----------------------------------------------------------------------------------

## Liegen alle Dreiecke eines flachen Netzes so, dass man sie von oben sieht? Godot zeigt die Seite,
## von der aus die Ecken im Uhrzeigersinn laufen.
func _faces_up(mesh: ArrayMesh) -> bool:
	var arrays: Array = mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var seen: int = 0
	for i: int in range(0, indices.size(), 3):
		var first: Vector3 = points[indices[i]]
		var up: float = (points[indices[i + 1]] - first).cross(points[indices[i + 2]] - first).y
		if up > 0.000001:
			return false
		if up < -0.000001:
			seen += 1
	return seen > 0


func _build_world() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	var floor_body: StaticBody3D = StaticBody3D.new()
	floor_body.collision_layer = Balance.LAYER_WORLD
	floor_body.collision_mask = 0
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.shape = box
	floor_body.add_child(shape)
	_world.add_child(floor_body)
	_zombies_root = Node3D.new()
	_world.add_child(_zombies_root)
	_chests_root = Node3D.new()
	_world.add_child(_chests_root)
	_player = FakePlayer.new()
	_world.add_child(_player)
	for at: Vector3 in [Vector3(-12.0, 0.0, -9.0), Vector3(12.0, 0.0, -9.0), Vector3(0.0, 0.0, -13.0)]:
		var marker: Marker3D = Marker3D.new()
		marker.position = at
		marker.set_meta("active", true)
		marker.add_to_group("zombie_spawns")
		_world.add_child(marker)
	_spawner = (load(SPAWNER_PATH) as GDScript).new()
	_spawner.set("zombie_parent", _zombies_root)
	_world.add_child(_spawner)
	_waves = (load(WAVE_MANAGER_PATH) as GDScript).new()
	_waves.set("spawner", _spawner)
	_waves.set("auto_start", false)
	_world.add_child(_waves)


func _make_boss(wave: int, at: Vector3) -> CharacterBody3D:
	var boss: CharacterBody3D = (load(BOSS_PATH) as GDScript).new()
	boss.call("setup", "boss", wave)
	boss.position = at
	_zombies_root.add_child(boss)
	return boss


## Wartet, bis der Zombie auf dem Boden steht (is_on_floor braucht echte Physik-Schritte).
func _land(zombie: CharacterBody3D) -> void:
	for i: int in 30:
		await physics_frame
		if zombie.is_on_floor():
			return


func _step(zombie: Node, seconds: float) -> void:
	for i: int in roundi(seconds / STEP):
		zombie.call("_physics_process", STEP)


## Treibt den Boss an, bis er zur Druckwelle ausholt. false, wenn er es in der Zeit nicht tut.
func _step_until_stomp(boss: Node, seconds: float) -> bool:
	for i: int in roundi(seconds / STEP):
		if bool(boss.call("is_stomping")):
			return true
		boss.call("_physics_process", STEP)
	return bool(boss.call("is_stomping"))


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		printerr("FEHLER: " + message)


func _check_near(actual: float, expected: float, message: String) -> void:
	_check(absf(actual - expected) <= 0.01, "%s (erwartet %.3f, ist %.3f)" % [message, expected, actual])
