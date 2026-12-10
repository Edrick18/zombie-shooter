extends RefCounted
## Wellenplan (Abschnitt 8 "Zombies"): Zusammensetzung, Reihenfolge und Faktoren je Welle.
## Reine Rechenfunktionen ohne Zufall: dieselbe Welle ergibt immer dieselbe Liste.
## Besitzer: Fundament. Einbinden mit: const WavePlan := preload("res://scripts/core/wave_plan.gd")

const Balance := preload("res://scripts/core/balance.gd")

const TYPE_WALKER: String = "walker"
const TYPE_SPRINTER: String = "sprinter"
const TYPE_ELITE: String = "elite"
const TYPE_BOSS: String = "boss"


## Zombies der Welle ohne Elite und Boss: 6 + 4 * Welle, in einer Boss-Welle nur
## Balance.BOSS_WAVE_NORMAL_SHARE davon (kaufmännisch gerundet).
static func normal_count(wave: int) -> int:
	var w: int = maxi(wave, 1)
	var count: int = Balance.WAVE_BASE_COUNT + Balance.WAVE_COUNT_PER_WAVE * w
	if is_boss_wave(w):
		return roundi(float(count) * Balance.BOSS_WAVE_NORMAL_SHARE)
	return count


## Ist das eine Boss-Welle (jede Balance.BOSS_WAVE_EVERY-te)?
static func is_boss_wave(wave: int) -> bool:
	var w: int = maxi(wave, 1)
	return w % Balance.BOSS_WAVE_EVERY == 0


## Anzahl Bosse der Welle (0 oder 1).
static func boss_count(wave: int) -> int:
	return 1 if is_boss_wave(wave) else 0


## Der wievielte Auftritt des Bosses das ist (Welle 5 = 1, Welle 10 = 2), mindestens 1.
static func boss_appearance(wave: int) -> int:
	return maxi(1, maxi(wave, 1) / Balance.BOSS_WAVE_EVERY)


## So viele Sprinter ruft der Boss dieser Welle je Mal.
static func summon_count(wave: int) -> int:
	return Balance.BOSS_SUMMON_COUNT + Balance.BOSS_SUMMON_PER_APPEARANCE * (boss_appearance(wave) - 1)


## Sprinter-Anteil der Welle in Prozent (0, 20 oder 35).
static func sprinter_share_percent(wave: int) -> int:
	return _step_value(Balance.SPRINTER_SHARE_STEPS, wave)


## Anzahl Sprinter: Anteil von normal_count, kaufmännisch gerundet (ab ,5 aufwärts).
static func sprinter_count(wave: int) -> int:
	return (normal_count(wave) * sprinter_share_percent(wave) + 50) / 100


## Anzahl Schlurfer der Welle.
static func walker_count(wave: int) -> int:
	return normal_count(wave) - sprinter_count(wave)


## Anzahl Elite-Zombies (zusätzlich zu normal_count): ab Welle 2 eine, ab 6 zwei, ab 10 drei.
## In Boss-Wellen keine: Dort ist der Boss der Stargast.
static func elite_count(wave: int) -> int:
	return 0 if is_boss_wave(wave) else _step_value(Balance.ELITE_COUNT_STEPS, wave)


## Alle Zombies der Welle einschließlich Elite und Boss (ohne die Verstärkung, die er ruft).
static func total_count(wave: int) -> int:
	return normal_count(wave) + elite_count(wave) + boss_count(wave)


## Geordnete Spawn-Liste der Welle mit den Typen "walker", "sprinter", "elite", "boss".
## Sprinter sind gleichmäßig zwischen die Schlurfer gestreut, Elite gleichmäßig über die Welle
## verteilt (eine Elite kommt in der Mitte, nie als Erste).
static func spawn_list(wave: int) -> Array[String]:
	var normals: int = normal_count(wave)
	var sprinters: int = sprinter_count(wave)
	var elites: int = elite_count(wave)
	var list: Array[String] = []
	var elites_placed: int = 0
	for i: int in normals:
		# Sprinter an den Stellen, an denen der gestreckte Zähler eine ganze Zahl überschreitet.
		var is_sprinter: bool = ((i + 1) * sprinters) / normals > (i * sprinters) / normals
		list.append(TYPE_SPRINTER if is_sprinter else TYPE_WALKER)
		# Elite j (ab 1) folgt nach j * normals / (elites + 1) normalen Zombies.
		while elites_placed < elites and i + 1 >= ((elites_placed + 1) * normals) / (elites + 1):
			list.append(TYPE_ELITE)
			elites_placed += 1
	if is_boss_wave(wave):
		list.insert(mini(Balance.BOSS_SPAWN_AFTER, list.size()), TYPE_BOSS)
	return list


## Lebens-Faktor: 1 + 0.12 * (Welle - 1) bis Welle 10, danach je weiterer Welle mal 1,1
## (Welle 11 = Faktor von Welle 10 mal 1,1, Welle 12 mal 1,21 usw.).
static func hp_factor(wave: int) -> float:
	var w: int = maxi(wave, 1)
	var linear_wave: int = mini(w, Balance.HP_FACTOR_LINEAR_UNTIL_WAVE)
	var factor: float = 1.0 + Balance.HP_FACTOR_PER_WAVE * float(linear_wave - 1)
	if w > Balance.HP_FACTOR_LINEAR_UNTIL_WAVE:
		factor *= pow(Balance.HP_FACTOR_LATE_MULTIPLIER, float(w - Balance.HP_FACTOR_LINEAR_UNTIL_WAVE))
	return factor


## Tempo der Schlurfer: 1,6 m/s in Welle 1, je Welle +0,1 bis höchstens 3,0.
static func walker_speed(wave: int) -> float:
	var w: int = maxi(wave, 1)
	return minf(Balance.WALKER_SPEED_MAX, Balance.WALKER_SPEED_START + Balance.WALKER_SPEED_PER_WAVE * float(w - 1))


## Sekunden zwischen zwei Spawns: max(0.4, 1.5 - 0.1 * Welle) bis Welle 11, danach je Welle
## 0,02 s kürzer bis zum Boden von 0,15 s.
static func spawn_interval(wave: int) -> float:
	var w: int = maxi(wave, 1)
	var interval: float = maxf(Balance.SPAWN_INTERVAL_MIN, Balance.SPAWN_INTERVAL_BASE - Balance.SPAWN_INTERVAL_PER_WAVE * float(w))
	if w > Balance.SPAWN_INTERVAL_LATE_FROM_WAVE:
		interval -= Balance.SPAWN_INTERVAL_LATE_PER_WAVE * float(w - Balance.SPAWN_INTERVAL_LATE_FROM_WAVE)
	return maxf(Balance.SPAWN_INTERVAL_FLOOR, interval)


## So viele Zombies dürfen in dieser Welle gleichzeitig leben: 24 bis Welle 10, danach je Welle
## 2 mehr, höchstens 48.
static func max_alive(wave: int) -> int:
	var late_waves: int = maxi(0, maxi(wave, 1) - Balance.HP_FACTOR_LINEAR_UNTIL_WAVE)
	return mini(Balance.MAX_ZOMBIES_ALIVE_CAP, Balance.MAX_ZOMBIES_ALIVE + Balance.MAX_ZOMBIES_ALIVE_PER_LATE_WAVE * late_waves)


## Faktor auf den Schaden der Zombies: 1,0 bis Welle 5, danach je Welle 5 % mehr.
static func damage_factor(wave: int) -> float:
	return 1.0 + Balance.ZOMBIE_DAMAGE_PER_WAVE * float(maxi(0, maxi(wave, 1) - Balance.ZOMBIE_DAMAGE_FROM_WAVE))


## Effekt-Faktor für feste Schadenswerte der Upgrades: bis Welle 10 0,75 mal Lebens-Faktor
## (mindestens 1), danach je Welle mal 1,04. Das Leben der Zombies wächst dann je Welle mal 1,1:
## Feste Schadenswerte fallen in späten Wellen also zurück.
static func effect_factor(wave: int) -> float:
	var w: int = maxi(wave, 1)
	var linear_wave: int = mini(w, Balance.HP_FACTOR_LINEAR_UNTIL_WAVE)
	var factor: float = Balance.EFFECT_FACTOR_SHARE * hp_factor(linear_wave)
	if w > Balance.HP_FACTOR_LINEAR_UNTIL_WAVE:
		factor *= pow(Balance.EFFECT_FACTOR_LATE_MULTIPLIER, float(w - Balance.HP_FACTOR_LINEAR_UNTIL_WAVE))
	return maxf(Balance.EFFECT_FACTOR_MIN, factor)


## Maximal-Leben eines Zombies dieses Typs in dieser Welle (Grundwert mal Lebens-Faktor).
static func zombie_hp(type: String, wave: int) -> float:
	var hp: float = float(_type_def(type)["hp"]) * hp_factor(wave)
	if type == TYPE_BOSS:
		hp *= 1.0 + Balance.BOSS_HP_PER_APPEARANCE * float(boss_appearance(wave) - 1)
	return hp


## Lauftempo eines Zombies dieses Typs in dieser Welle.
static func zombie_speed(type: String, wave: int) -> float:
	if type == TYPE_WALKER:
		return walker_speed(wave)
	var speed: float = float(_type_def(type)["speed"])
	if type == TYPE_SPRINTER:
		# Sprinter legen ab Welle 10 je Welle etwas zu.
		var late_waves: int = maxi(0, maxi(wave, 1) - Balance.HP_FACTOR_LINEAR_UNTIL_WAVE)
		speed = minf(Balance.SPRINTER_SPEED_MAX, speed + Balance.SPRINTER_SPEED_PER_LATE_WAVE * float(late_waves))
	return speed


## Schaden eines Schlags dieses Zombie-Typs in dieser Welle (Grundwert mal damage_factor).
static func zombie_damage(type: String, wave: int = 1) -> float:
	return float(_type_def(type)["damage"]) * damage_factor(wave)


## Alles Wichtige einer Welle in einem Dictionary mit den Schlüsseln:
## wave (int), spawns (Array[String]), total (int), hp_factor (float), walker_speed (float),
## spawn_interval (float), effect_factor (float), max_alive (int), damage_factor (float).
static func plan(wave: int) -> Dictionary:
	var w: int = maxi(wave, 1)
	var spawns: Array[String] = spawn_list(w)
	return {
		"wave": w,
		"spawns": spawns,
		"total": spawns.size(),
		"hp_factor": hp_factor(w),
		"walker_speed": walker_speed(w),
		"spawn_interval": spawn_interval(w),
		"effect_factor": effect_factor(w),
		"max_alive": max_alive(w),
		"damage_factor": damage_factor(w),
	}


static func _type_def(type: String) -> Dictionary:
	if Balance.ZOMBIE_TYPES.has(type):
		return Balance.ZOMBIE_TYPES[type]
	return Balance.ZOMBIE_TYPES[TYPE_WALKER]


## Wert des letzten Eintrags [ab Welle, Wert], dessen Welle erreicht ist, sonst 0.
static func _step_value(steps: Array, wave: int) -> int:
	var result: int = 0
	for step: Array in steps:
		if wave >= int(step[0]):
			result = int(step[1])
	return result
