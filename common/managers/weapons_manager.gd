extends Node3D

@onready var ray_cast_origin: Node3D = $RayCastOrigin
@onready var weapon_ray_cast: RayCast3D = $RayCastOrigin/WeaponRayCast
@onready var main_camera: Camera3D = %MainCamera

# Smooth follow settings for viewmodel
@export var follow_speed: float = 60.0

# Slot order in player.tscn:
# 0 = AssualtRifle (Key 1), 1 = Pistol (Key 2), 2 = Knife (Key 3), 3 = Molotov (Key 4)
# Additional weapons (e.g. AssualtBurstRifle, LMG) remain accessible via mouse wheel.
@export var weapons_array: Array[Node3D] = []
var current_weapon_index: int = 0
var current_weapon: Node3D

# Track aim mode state
var current_aim_mode: bool = false

# Weapon switch state
var is_switching: bool = false
var switch_tween: Tween
var _auto_switch_token: int = 0


func _ready() -> void:
	# Exclude owning player body from WeaponRayCast so shots never self-collide
	var owner_player := get_parent() as CollisionObject3D
	if weapon_ray_cast and owner_player:
		weapon_ray_cast.add_exception(owner_player)

	current_weapon_index = 0
	_setup_current_weapon()

	# Connect to input signals
	Global.fire_input.connect(_on_fire_input)
	Global.reload_input.connect(_on_reload_input)
	Global.weapon_switch_next.connect(switch_to_next_weapon)
	Global.weapon_switch_prev.connect(switch_to_previous_weapon)
	Global.weapon_switch_slot.connect(switch_to_slot)
	Global.aim_mode_changed.connect(_on_aim_mode_changed)


func _setup_current_weapon() -> void:
	if weapons_array.is_empty():
		return

	# Initialize all weapons
	for weapon in weapons_array:
		weapon.initialize(main_camera, weapon_ray_cast, ray_cast_origin)
		weapon.deactivate()

	current_weapon = weapons_array[current_weapon_index]
	var use_aim: bool = current_aim_mode and bool(current_weapon.allow_aim_mode)
	current_weapon.activate(use_aim)
	Global.weapon_switched.emit(current_weapon)
	Global.bullets_changed.emit()


func _process(delta: float) -> void:
	if not current_weapon:
		return

	# Smoothly interpolate viewmodel position and rotation to follow camera
	var target_transform := main_camera.global_transform
	global_position = global_position.lerp(target_transform.origin, minf(1.0, follow_speed * delta))
	var current_basis := global_transform.basis
	var target_basis := target_transform.basis
	global_transform.basis = current_basis.slerp(target_basis, minf(1.0, follow_speed * delta))

	# Continuous firing for automatic weapons (burst_mode = true)
	if not is_switching and not Global.in_vehicle and Input.is_action_pressed("fire") and current_weapon.burst_mode:
		current_weapon.try_fire(false)


func _on_fire_input() -> void:
	if is_switching or not current_weapon:
		return
	var fired: bool = current_weapon.try_fire(true)
	if fired and current_weapon.is_projectile and Bullets._get_ammo(current_weapon.bullet_type) <= 0:
		_schedule_auto_switch_from_empty()


func _schedule_auto_switch_from_empty() -> void:
	_auto_switch_token += 1
	var token := _auto_switch_token
	get_tree().create_timer(0.45).timeout.connect(func() -> void:
		if token != _auto_switch_token:
			return
		if not current_weapon:
			return
		if current_weapon.is_projectile and Bullets._get_ammo(current_weapon.bullet_type) <= 0:
			switch_to_slot(1)
	)


func _on_reload_input() -> void:
	if is_switching or not current_weapon or current_weapon.is_melee_weapon:
		return
	current_weapon.start_reload()


func _on_aim_mode_changed(aim_mode: bool) -> void:
	current_aim_mode = aim_mode


# Direct CS 1.6 slot switching: 1 (Rifle), 2 (Pistol), 3 (Knife), 4 (Molotov)
func switch_to_slot(slot: int) -> void:
	for i in range(weapons_array.size()):
		var w := weapons_array[i]
		if w and w.weapon_slot == slot:
			# Avoid switching into an empty throwable (e.g. 0 Molotovs left)
			if w.is_projectile and Bullets._get_ammo(w.bullet_type) <= 0:
				return
			switch_weapon(i)
			return


func switch_to_next_weapon() -> void:
	if weapons_array.is_empty():
		return
	var count := weapons_array.size()
	for step in range(1, count + 1):
		var next_index := (current_weapon_index + step) % count
		var candidate := weapons_array[next_index]
		if candidate.is_projectile and Bullets._get_ammo(candidate.bullet_type) <= 0:
			continue
		switch_weapon(next_index)
		return


func switch_to_previous_weapon() -> void:
	if weapons_array.is_empty():
		return
	var count := weapons_array.size()
	for step in range(1, count + 1):
		var prev_index := (current_weapon_index - step + count) % count
		var candidate := weapons_array[prev_index]
		if candidate.is_projectile and Bullets._get_ammo(candidate.bullet_type) <= 0:
			continue
		switch_weapon(prev_index)
		return


func switch_weapon(index: int) -> void:
	if index < 0 or index >= weapons_array.size():
		return
	if index == current_weapon_index and not is_switching:
		return

	# Cancel pending auto-switch timer
	_auto_switch_token += 1

	# Kill any in-progress switch tween
	if switch_tween:
		switch_tween.kill()

	# Deactivate all weapons immediately (cancels any active reload cleanly like CS 1.6!)
	for weapon in weapons_array:
		weapon.deactivate()

	current_weapon_index = index
	current_weapon = weapons_array[current_weapon_index]
	is_switching = true

	# If target weapon does not support ADS, notify crosshair/camera cleanly
	var target_aim: bool = current_aim_mode and bool(current_weapon.allow_aim_mode)
	if current_aim_mode and not current_weapon.allow_aim_mode:
		Global.active_camera_fov_changed.emit(75.0)

	switch_tween = create_tween()
	switch_tween.set_ease(Tween.EASE_IN_OUT)
	switch_tween.set_trans(Tween.TRANS_SINE)

	# Crisp CS 1.6 pullout animation (0.30s total)
	switch_tween.tween_property(self, "rotation_degrees:x", -28.0, 0.12)

	switch_tween.tween_callback(func() -> void:
		current_weapon.activate(target_aim)
		Global.weapon_switched.emit(current_weapon)
		Global.bullets_changed.emit()
	)

	switch_tween.tween_property(self, "rotation_degrees:x", 4.0, 0.12)
	switch_tween.tween_property(self, "rotation_degrees:x", 0.0, 0.06)

	switch_tween.tween_callback(func() -> void:
		is_switching = false
	)


func get_current_mag() -> int:
	return current_weapon.get_current_mag() if current_weapon else -1


func get_current_ammo() -> int:
	return current_weapon.get_current_ammo() if current_weapon else -1


func get_max_ammo() -> int:
	return current_weapon.get_max_ammo() if current_weapon else -1
