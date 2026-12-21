extends Node3D

@export_group("weapon settings")
@export var weapon_slot: int = 0 # 1=Rifle, 2=Pistol, 3=Knife, 4=Molotov, 0=scroll-only extra
@export var weapon_display_name: String = ""
@export var is_melee_weapon: bool = false
@export var allow_aim_mode: bool = true

# Projectiles (e.g. Molotov)
@export var is_projectile: bool = false
@export var throwable_scene: PackedScene
@export var throw_speed: float = 18.0
@export var throw_up_boost: float = 4.2
@export var firing_distance: float = 20.0

@export var fps_arms_root: Node3D

@export var animation_player: AnimationPlayer
@export var animation_fire: String = "_fire"
@export var animation_reload: String = "_reload"

@export_group("bullets")
@export var bullet_type: Bullets.AmmoType = Bullets.AmmoType.PISTOL
@export var damage: float = 100.0
@export var cooldown: float = 1.0 # cooldown between shots
@export var burst_mode: bool = false # true = full-auto continuous fire while held
@export var consume: int = 1
@export var reload_required: bool = true
@export var mag_capacity: int = 30
@export var reload_time: float = 1.5

@export_group("gameplay connections")
@export var focused_aim_fov: float = 60.0
@export var focused_aim_angle: float = 0.0
@export var standard_aim_angle: float = 2.0

@export_group("cs16 accuracy & recoil")
@export var base_spread_stand: float = 0.25
@export var base_spread_crouch: float = 0.09
@export var base_spread_aim: float = 0.05
@export var move_spread_max: float = 3.5
@export var move_spread_ref_speed: float = 6.2
@export var crouch_move_spread_mult: float = 0.45
@export var jump_spread: float = 6.0

@export var recoil_bloom_per_shot: float = 0.5
@export var recoil_bloom_max: float = 4.0
@export var recoil_bloom_crouch_mult: float = 0.65
@export var recoil_recovery_rate: float = 9.0
@export var spray_reset_delay: float = 0.28
@export var spray_reset_rate: float = 12.0
@export var spray_pattern: PackedVector2Array = PackedVector2Array() # (yaw_deg, pitch_deg)
@export var recoil_kick_scale: float = 0.75
@export var crouch_recoil_mult: float = 0.72
@export var show_tracers: bool = true

# Aim transition settings
const AIM_TRANSITION_DURATION: float = 0.16
const HITSCAN_COLLISION_MASK: int = 7 # Layer 1 props/world, Layer 2 enemy bones, Layer 3 CSG/barrels

@export_group("sfx")
@export var firing_sfx: AudioStreamPlayer3D
@export var reload_sfx: AudioStreamPlayer3D
@export var empty_mag_sfx: AudioStreamPlayer3D

@export_group("vfx")
@export var firing_vfx: PackedScene
@export var muzzle_flash_position: Marker3D
@export var bullet_decal: PackedScene

@onready var standard_aim_position: Marker3D = $StandardAimPosition
@onready var focused_aim_position: Marker3D = $FocusedAimPosition

var is_aimed: bool = false

# Weapon state variables
var can_fire: bool = true
var is_reloading: bool = false
var current_mag: int = 0
var played_empty_sound_this_press: bool = false

# CS 1.6 live recoil / accuracy state
var recoil_bloom: float = 0.0
var spray_index: float = 0.0
var time_since_last_shot: float = 999.0
var player_horiz_speed: float = 0.0
var player_velocity: Vector3 = Vector3.ZERO
var player_is_crouching: bool = false
var player_on_floor: bool = true

# References
var main_camera: Camera3D
var weapon_ray_cast: RayCast3D
var ray_cast_origin: Node3D

@onready var cooldown_timer: Timer = $CooldownTimer
@onready var reload_timer: Timer = $ReloadTimer

var aim_tween: Tween
var kick_tween: Tween
var _last_emitted_spread: float = -1.0
var _last_emitted_crouch: bool = false
var _last_emitted_aim: bool = false


func _ready() -> void:
	Global.aim_mode_changed.connect(_on_aim_mode_changed)
	Global.player_velocity_changed.connect(_on_player_velocity_changed)
	Global.player_crouch_changed.connect(_on_player_crouch_changed)
	Global.player_floor_state_changed.connect(_on_player_floor_state_changed)

	if has_node("TestCamera"):
		$TestCamera.visible = false
	if has_node("TestTarget"):
		$TestTarget.visible = false

	current_mag = mag_capacity if reload_required else -1
	set_process(false)


func initialize(camera: Camera3D, raycast: RayCast3D, raycast_origin: Node3D) -> void:
	main_camera = camera
	weapon_ray_cast = raycast
	ray_cast_origin = raycast_origin


func activate(current_aim_mode: bool = false) -> void:
	visible = true
	can_fire = true
	is_reloading = false
	recoil_bloom = 0.0
	spray_index = 0.0
	time_since_last_shot = 999.0
	_last_emitted_spread = -1.0

	if aim_tween:
		aim_tween.kill()
		aim_tween = null
	if kick_tween:
		kick_tween.kill()
		kick_tween = null

	if weapon_ray_cast:
		weapon_ray_cast.target_position = Vector3(0.0, 0.0, -firing_distance)

	is_aimed = current_aim_mode and allow_aim_mode
	if fps_arms_root:
		fps_arms_root.transform = focused_aim_position.transform if is_aimed else standard_aim_position.transform

	if is_aimed:
		Global.active_camera_fov_changed.emit(focused_aim_fov)

	set_process(true)
	_emit_spread_update(true)


func deactivate() -> void:
	visible = false
	set_process(false)
	cancel_reload()
	if aim_tween:
		aim_tween.kill()
		aim_tween = null
	if kick_tween:
		kick_tween.kill()
		kick_tween = null


func cancel_reload() -> void:
	if is_reloading:
		is_reloading = false
		if reload_timer:
			reload_timer.stop()
		if reload_sfx:
			reload_sfx.stop()
		if animation_player and animation_player.is_playing():
			animation_player.stop()
		Global.bullets_changed.emit()


func _process(delta: float) -> void:
	time_since_last_shot += delta

	# Smoothly decay recoil bloom when not shooting
	var recovery := recoil_recovery_rate * (1.25 if player_is_crouching else 1.0)
	recoil_bloom = maxf(0.0, recoil_bloom - recovery * delta)

	# Decay spray pattern index after brief pause (CS 1.6 spray reset)
	if time_since_last_shot >= spray_reset_delay and spray_index > 0.0:
		spray_index = maxf(0.0, spray_index - spray_reset_rate * delta)

	_emit_spread_update(false)


func _on_player_velocity_changed(vel: Vector3) -> void:
	player_velocity = vel
	player_horiz_speed = Vector2(vel.x, vel.z).length()


func _on_player_crouch_changed(crouching: bool) -> void:
	player_is_crouching = crouching
	if visible:
		_emit_spread_update(true)


func _on_player_floor_state_changed(on_floor: bool) -> void:
	player_on_floor = on_floor
	if visible:
		_emit_spread_update(true)


func get_weapon_kind() -> String:
	if is_melee_weapon:
		return "melee"
	if is_projectile:
		return "throwable"
	return "gun"


func get_current_spread_deg() -> float:
	if is_melee_weapon:
		return 0.0
	if is_projectile:
		return 0.55 if player_is_crouching else 0.9

	var base := base_spread_stand
	if is_aimed:
		base = base_spread_aim
	elif player_is_crouching:
		base = base_spread_crouch

	var move_factor := clampf(player_horiz_speed / maxf(0.01, move_spread_ref_speed), 0.0, 1.35)
	var move_penalty := move_spread_max * move_factor
	if player_is_crouching:
		move_penalty *= crouch_move_spread_mult
	if is_aimed:
		move_penalty *= 0.6

	var air_penalty := 0.0 if player_on_floor else jump_spread
	return base + move_penalty + air_penalty + recoil_bloom


func _emit_spread_update(force: bool) -> void:
	var spread := get_current_spread_deg()
	if force or absf(spread - _last_emitted_spread) > 0.01 or player_is_crouching != _last_emitted_crouch or is_aimed != _last_emitted_aim:
		_last_emitted_spread = spread
		_last_emitted_crouch = player_is_crouching
		_last_emitted_aim = is_aimed
		Global.weapon_spread_updated.emit(spread, player_is_crouching, is_aimed, get_weapon_kind())


func try_fire(is_initial_press: bool = false) -> bool:
	if is_initial_press:
		played_empty_sound_this_press = false

	if not can_fire or is_reloading:
		return false

	if not is_melee_weapon:
		if reload_required and current_mag < consume:
			start_reload()
			if empty_mag_sfx and not played_empty_sound_this_press:
				empty_mag_sfx.play()
				played_empty_sound_this_press = true
			return false

		if not reload_required and Bullets._get_ammo(bullet_type) < consume and Bullets._get_ammo(bullet_type) != -1:
			if empty_mag_sfx and not played_empty_sound_this_press:
				empty_mag_sfx.play()
				played_empty_sound_this_press = true
			return false

		if Bullets._get_ammo(bullet_type) == 0 and not reload_required:
			if empty_mag_sfx and not played_empty_sound_this_press:
				empty_mag_sfx.play()
				played_empty_sound_this_press = true
			return false

	fire_weapon()
	return true


func fire_weapon() -> void:
	# Consume ammo
	if not is_melee_weapon:
		if reload_required:
			current_mag -= consume
		else:
			if not Bullets._consume_ammo(bullet_type, consume):
				return
		Global.bullets_changed.emit()

	# Play fire animation from frame 0 so rapid shots / throws always trigger cleanly
	if animation_player and animation_fire:
		animation_player.stop()
		animation_player.play(animation_fire)

	if firing_sfx:
		firing_sfx.play()

	# Start cooldown
	can_fire = false
	cooldown_timer.start(cooldown)

	# Throwable path (Molotov)
	if is_projectile and throwable_scene:
		_throw_projectile()
		Global.camera_shake.emit()
		return

	# Muzzle flash VFX (ranged hitscan weapons only)
	if not is_melee_weapon and firing_vfx and muzzle_flash_position:
		var muzzle_instance := firing_vfx.instantiate()
		muzzle_flash_position.add_child(muzzle_instance)

	# Compute CS 1.6 shot spread + deterministic spray pattern BEFORE incrementing
	var spread_deg := get_current_spread_deg()
	var spray_offset := Vector2.ZERO
	if not is_melee_weapon and not spray_pattern.is_empty():
		var idx := clampi(int(round(spray_index)), 0, spray_pattern.size() - 1)
		spray_offset = spray_pattern[idx]
		var pattern_mult := 1.0
		if player_is_crouching:
			pattern_mult *= crouch_recoil_mult
		if is_aimed:
			pattern_mult *= 0.65
		spray_offset *= pattern_mult

	# Instant Hitscan raycast from pure aim center (CameraHolder — never biased by viewmodel lag or camera punch!)
	_perform_hitscan(spread_deg, spray_offset)

	# Apply progressive recoil & bloom for guns
	if not is_melee_weapon:
		var bloom_add := recoil_bloom_per_shot
		if player_is_crouching:
			bloom_add *= recoil_bloom_crouch_mult
		if is_aimed:
			bloom_add *= 0.75
		recoil_bloom = minf(recoil_bloom_max, recoil_bloom + bloom_add)
		var max_idx := float(max(spray_pattern.size() - 1, 20))
		spray_index = minf(spray_index + 1.0, max_idx)
		time_since_last_shot = 0.0

		_apply_viewmodel_kick()
		Global.camera_recoil_kick.emit(spray_offset.y, spray_offset.x, recoil_kick_scale)
		Global.camera_shake.emit()
		_emit_spread_update(true)


func _get_aim_origin_node() -> Node3D:
	if main_camera:
		var parent := main_camera.get_parent()
		if parent is Node3D:
			return parent as Node3D
		return main_camera
	return self


func _perform_hitscan(spread_deg: float, spray_offset: Vector2) -> void:
	var aim_node := _get_aim_origin_node()
	var origin := aim_node.global_position
	var aim_basis := aim_node.global_transform.basis

	# Uniform circular cone random spread + CS 1.6 deterministic spray offset
	var r := sqrt(randf()) * spread_deg
	var theta := randf() * TAU
	var total_yaw_deg := spray_offset.x + cos(theta) * r
	var total_pitch_deg := spray_offset.y + sin(theta) * r

	# Godot right-handed: +Y yaw rotates left, so -yaw rotates right; +X pitch rotates nose UP
	var local_dir := (
		Basis(Vector3.UP, -deg_to_rad(total_yaw_deg))
		* Basis(Vector3.RIGHT, deg_to_rad(total_pitch_deg))
		* Vector3.FORWARD
	).normalized()
	var world_dir := (aim_basis * local_dir).normalized()
	var end_pos := origin + world_dir * firing_distance

	var space_state := get_world_3d().direct_space_state
	if not space_state:
		return

	var exclude: Array[RID] = []
	if Global.player is CollisionObject3D:
		exclude.append(Global.player.get_rid())

	var hit_result: Dictionary = {}
	var fallback_char_hit: Dictionary = {}

	# Pass through enemy root capsules (layer 1) to reliably hit exact PhysicalBone3D hitboxes (layer 2, 2x headshot!)
	for _attempt in range(5):
		var query := PhysicsRayQueryParameters3D.create(origin, end_pos, HITSCAN_COLLISION_MASK, exclude)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var result := space_state.intersect_ray(query)
		if result.is_empty():
			break

		var collider: Object = result["collider"]
		if collider is CollisionObject3D and collider.is_in_group("character"):
			if fallback_char_hit.is_empty():
				fallback_char_hit = result
			exclude.append((collider as CollisionObject3D).get_rid())
			continue

		hit_result = result
		break

	# If ray passed through a character capsule and hit nothing (or hit a distant wall far behind), keep capsule hit
	if not fallback_char_hit.is_empty():
		if hit_result.is_empty():
			hit_result = fallback_char_hit
		else:
			var char_dist: float = origin.distance_to(fallback_char_hit["position"] as Vector3)
			var next_dist: float = origin.distance_to(hit_result["position"] as Vector3)
			if next_dist - char_dist > 0.85:
				hit_result = fallback_char_hit

	var tracer_end := end_pos
	if not hit_result.is_empty():
		var collider: Object = hit_result["collider"]
		var hit_point: Vector3 = hit_result["position"]
		var hit_normal: Vector3 = hit_result["normal"]
		tracer_end = hit_point

		var is_enemy_or_bone := false
		if collider is Node:
			is_enemy_or_bone = collider.is_in_group("character") or (collider is PhysicalBone3D)

		# Bullet decal on static geometry / props / barrels (never smeared on zombies)
		if not is_melee_weapon and not is_enemy_or_bone and bullet_decal:
			var decal_instance := bullet_decal.instantiate() as Node3D
			var scene_root: Node = get_tree().current_scene if get_tree().current_scene else get_tree().root
			scene_root.add_child(decal_instance)
			decal_instance.global_position = hit_point
			var up_vector := Vector3.UP
			if absf(hit_normal.dot(Vector3.UP)) > 0.99:
				up_vector = Vector3.FORWARD
			decal_instance.look_at(hit_point + hit_normal, up_vector)

		# Apply damage (supports Enemy, PhysicalBone3D headshots, ExplodingBarrel)
		if collider and collider.has_method("get_damage"):
			collider.get_damage(damage, world_dir)

	# Lightweight instant hitscan tracer line
	if not is_melee_weapon and show_tracers:
		_spawn_tracer(origin, aim_basis, tracer_end)


func _spawn_tracer(origin: Vector3, aim_basis: Basis, target: Vector3) -> void:
	var start := origin + aim_basis.x * 0.14 - aim_basis.y * 0.11 - aim_basis.z * 0.48
	var dist := start.distance_to(target)
	if dist < 0.8:
		return
	var clamped_dist := minf(dist, 90.0)
	var dir := (target - start).normalized()
	var end := start + dir * clamped_dist

	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.012, 0.012, clamped_dist)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.88, 0.48, 0.65)
	mat.no_depth_test = false
	box.material = mat
	mesh_inst.mesh = box
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var scene_root: Node = get_tree().current_scene if get_tree().current_scene else get_tree().root
	scene_root.add_child(mesh_inst)
	var mid := (start + end) * 0.5
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	mesh_inst.look_at_from_position(mid, end, up)

	var tw := mesh_inst.create_tween()
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.045)
	tw.tween_callback(mesh_inst.queue_free)


func _apply_viewmodel_kick() -> void:
	if not fps_arms_root:
		return
	if aim_tween and aim_tween.is_running():
		return
	if kick_tween:
		kick_tween.kill()
	var base_tf := focused_aim_position.transform if is_aimed else standard_aim_position.transform
	var kick_back := 0.032 * recoil_kick_scale
	var kick_up := 0.008 * recoil_kick_scale
	fps_arms_root.position = base_tf.origin + Vector3(0.0, kick_up, kick_back)
	kick_tween = create_tween()
	kick_tween.set_ease(Tween.EASE_OUT)
	kick_tween.set_trans(Tween.TRANS_QUAD)
	kick_tween.tween_property(fps_arms_root, "position", base_tf.origin, 0.09)


func _throw_projectile() -> void:
	var aim_node := _get_aim_origin_node()
	var aim_basis := aim_node.global_transform.basis
	var forward := (-aim_basis.z).normalized()
	var spawn_pos := aim_node.global_position + forward * 0.55 - aim_basis.y * 0.08 + aim_basis.x * 0.14

	var proj := throwable_scene.instantiate() as Node3D
	var scene_root: Node = get_tree().current_scene if get_tree().current_scene else get_tree().root
	scene_root.add_child(proj)
	proj.global_position = spawn_pos

	var launch_vel := forward * throw_speed + Vector3.UP * throw_up_boost + player_velocity * 0.35
	if proj.has_method("launch"):
		proj.launch(launch_vel, Global.player)


func start_reload() -> void:
	if is_reloading or not reload_required:
		return
	if current_mag >= mag_capacity:
		return

	var available_ammo := Bullets._get_ammo(bullet_type)
	if available_ammo <= 0 and available_ammo != -1:
		return

	is_reloading = true
	if animation_player and animation_reload:
		animation_player.stop()
		animation_player.play(animation_reload)
	if reload_sfx:
		reload_sfx.play()
	reload_timer.start(reload_time)
	Global.bullets_changed.emit()


func _on_cooldown_timer_timeout() -> void:
	can_fire = true


func _on_reload_timer_timeout() -> void:
	if not is_reloading:
		return
	is_reloading = false

	var ammo_needed := mag_capacity - current_mag
	var available_ammo := Bullets._get_ammo(bullet_type)
	if available_ammo == -1:
		current_mag = mag_capacity
	else:
		var ammo_to_load: int = mini(ammo_needed, available_ammo)
		Bullets._consume_ammo(bullet_type, ammo_to_load)
		current_mag += ammo_to_load

	Global.bullets_changed.emit()


func get_current_mag() -> int:
	if is_melee_weapon or not reload_required:
		return -1
	return current_mag


func get_current_ammo() -> int:
	if is_melee_weapon:
		return -1
	return Bullets._get_ammo(bullet_type)


func get_max_ammo() -> int:
	if is_melee_weapon:
		return -1
	return Bullets._get_max_ammo(bullet_type)


func _on_aim_mode_changed(aim_mode: bool) -> void:
	if not visible or not allow_aim_mode:
		return

	is_aimed = aim_mode
	if aim_tween:
		aim_tween.kill()

	if fps_arms_root:
		aim_tween = create_tween()
		aim_tween.set_parallel(true)
		aim_tween.set_ease(Tween.EASE_IN_OUT)
		aim_tween.set_trans(Tween.TRANS_CUBIC)
		var target_transform := focused_aim_position.transform if aim_mode else standard_aim_position.transform
		aim_tween.tween_property(fps_arms_root, "transform", target_transform, AIM_TRANSITION_DURATION)

	if aim_mode:
		Global.active_camera_fov_changed.emit(focused_aim_fov)
	_emit_spread_update(true)
