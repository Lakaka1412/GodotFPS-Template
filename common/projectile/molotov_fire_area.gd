extends Area3D

@export var duration: float = 7.0
@export var fade_duration: float = 1.2
@export var damage_tick_interval: float = 0.5
@export var damage_per_tick: float = 15.0
@export var enemy_dps: float = 30.0
@export var player_dps: float = 30.0
@export var barrel_damage: float = 200.0

@onready var fire_particles: GPUParticles3D = $FireParticles
@onready var smoke_particles: GPUParticles3D = $SmokeParticles
@onready var pool_mesh: MeshInstance3D = $FuelPool
@onready var scorch_mesh: MeshInstance3D = $ScorchDisc
@onready var fire_light: OmniLight3D = $FireLight
@onready var ignition_sfx: AudioStreamPlayer3D = $IgnitionSFX

var _elapsed: float = 0.0
var _tick_timer: float = 0.0
var _base_light_energy: float = 3.2
var _pool_mat: StandardMaterial3D
var _scorch_mat: StandardMaterial3D
var _extinguishing: bool = false


func _ready() -> void:
	if fire_light:
		_base_light_energy = fire_light.light_energy
	if pool_mesh and pool_mesh.material_override is StandardMaterial3D:
		_pool_mat = pool_mesh.material_override.duplicate()
		pool_mesh.material_override = _pool_mat
	if scorch_mesh and scorch_mesh.material_override is StandardMaterial3D:
		_scorch_mat = scorch_mesh.material_override.duplicate()
		scorch_mesh.material_override = _scorch_mat

	if fire_particles:
		fire_particles.emitting = true
	if smoke_particles:
		smoke_particles.emitting = true
	if ignition_sfx:
		ignition_sfx.play()

	# Immediate first burn tick on shatter
	_apply_fire_damage()


func _physics_process(delta: float) -> void:
	_elapsed += delta
	_tick_timer += delta

	# Flickering warm light
	if fire_light:
		var flicker := 0.85 + 0.18 * sin(_elapsed * 21.0) + 0.1 * sin(_elapsed * 37.0 + 0.7)
		var fade := 1.0
		if _elapsed > duration - fade_duration:
			fade = clampf((duration - _elapsed) / maxf(0.01, fade_duration), 0.0, 1.0)
		fire_light.light_energy = _base_light_energy * flicker * fade

	# Start fading embers & pool near the end of duration
	if _elapsed >= duration - fade_duration and not _extinguishing:
		_extinguishing = true
		if fire_particles:
			fire_particles.emitting = false
		if smoke_particles:
			smoke_particles.emitting = false

	if _extinguishing:
		var fade := clampf((duration - _elapsed) / maxf(0.01, fade_duration), 0.0, 1.0)
		if _pool_mat:
			_pool_mat.albedo_color.a = 0.72 * fade
			_pool_mat.emission_energy_multiplier = 2.4 * fade
		if _scorch_mat:
			_scorch_mat.albedo_color.a = 0.55 * fade

	# Periodic burning DoT while flames are still active
	while _elapsed < duration - 0.35 and _tick_timer >= damage_tick_interval:
		_tick_timer -= damage_tick_interval
		_apply_fire_damage()

	if _elapsed >= duration:
		queue_free()


func _apply_fire_damage() -> void:
	var bodies := get_overlapping_bodies()
	var damaged_ids: Dictionary = {}

	for body in bodies:
		if not is_instance_valid(body):
			continue
		# Bone colliders belong to the enemy actor; resolve to the damage receiver.
		var target: Node = body
		while target and not target.has_method("get_damage") and target.get_parent():
			target = target.get_parent()
		if not target or not target.has_method("get_damage"):
			continue
		var bid := target.get_instance_id()
		if damaged_ids.has(bid):
			continue
		damaged_ids[bid] = true

		if target.is_in_group("player"):
			target.get_damage(damage_per_tick, Vector3.ZERO, false)
			if target.has_method("flash_damage"):
				target.flash_damage()
		elif target.is_in_group("character"):
			var away := (target.global_position - global_position)
			away.y = 0.0
			var dir := away.normalized() * 0.04 if away.length_squared() > 0.001 else Vector3.ZERO
			target.get_damage(damage_per_tick, dir)
		else:
			# Exploding barrels or other burnable props.
			target.get_damage(barrel_damage, Vector3.UP)
