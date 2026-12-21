extends CharacterBody3D


@export var walk_speed: float = 6.2
@export var sprint_speed: float = 8.5
@export var crouch_speed: float = 2.8
@export var aim_speed: float = 4.0
@export var jump_velocity: float = 6.8
var speed: float = 0.0
const GRAVITY: float = -20.0

# Counter-Strike 1.6 / GoldSrc style acceleration and friction
@export var ground_accel: float = 10.0
@export var ground_friction: float = 6.0
@export var stop_speed: float = 2.0
@export var air_accel: float = 12.0
@export var air_wish_speed_cap: float = 1.6

# Crouch dimensions
const STAND_HEIGHT: float = 1.85
const CROUCH_HEIGHT: float = 1.15
const STAND_EYE_HEIGHT: float = 1.7
const CROUCH_EYE_HEIGHT: float = 1.0
@export var crouch_transition_speed: float = 12.0
var is_crouching: bool = false
var current_height: float = STAND_HEIGHT
var current_eye_height: float = STAND_EYE_HEIGHT

# Jump buffer for crisp bunnyhop / ledge jumps
const JUMP_BUFFER_TIME: float = 0.08
var jump_buffer_timer: float = 0.0

@export var sensitivity: float = 0.01

# Head bob
const BOB_FREQ: float = 2.0
const BOB_AMP_WALK: float = 0.055
const BOB_AMP_SPRINT: float = 0.075
const BOB_AMP_CROUCH: float = 0.025
var t_bob: float = 0.0

var is_aiming: bool = false
var is_sprinting: bool = false

@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var camera_pivot: Node3D = $CameraPivot
@onready var camera_holder: Node3D = $CameraPivot/CameraHolder
@onready var camera: Camera3D = %MainCamera
@onready var audio_manager: Node3D = $AudioManager
@onready var weapons_manager: Node3D = $WeaponsManager

@export var weapon: Node3D
var walk_anim: float = 0.0
var sprint_anim: float = 0.0

# Animation blend speeds
const ANIM_BLEND_SPEED: float = 20.0

# Audio tracking
var was_on_floor: bool = true
var footstep_timer: float = 0.0
const FOOTSTEP_INTERVAL_WALK: float = 0.45
const FOOTSTEP_INTERVAL_SPRINT: float = 0.3
const FOOTSTEP_INTERVAL_CROUCH: float = 0.65

const MAX_HEALTH: float = 100.0
var current_health: float = 100.0
var is_alive: bool = true
const HIT_STAGGER: float = 40.0

var _stand_check_shape: CapsuleShape3D
var _damage_flash: ColorRect
var _damage_flash_tween: Tween


func _ready() -> void:
	Global.player = self
	Global.aim_mode_changed.connect(_on_aim_mode_changed)

	# Ensure capsule shape is unique per player instance
	if collision_shape and collision_shape.shape:
		collision_shape.shape = collision_shape.shape.duplicate()
		_stand_check_shape = CapsuleShape3D.new()
		var capsule := collision_shape.shape as CapsuleShape3D
		_stand_check_shape.radius = maxf(0.05, capsule.radius - 0.02) if capsule else 0.18
		_stand_check_shape.height = STAND_HEIGHT - 0.05

	Global.player_crouch_changed.emit(is_crouching)
	Global.player_floor_state_changed.emit(is_on_floor())


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		camera_pivot.rotate_y(-event.relative.x * sensitivity)
		camera_holder.rotate_x(-event.relative.y * sensitivity)
		camera_holder.rotation.x = clampf(camera_holder.rotation.x, deg_to_rad(-80.0), deg_to_rad(80.0))


func _physics_process(delta: float) -> void:
	# Gravity
	if not is_on_floor():
		velocity.y += GRAVITY * delta

	var on_floor_now := is_on_floor()

	# Detect landing from air
	if on_floor_now and not was_on_floor:
		if audio_manager:
			audio_manager.play_footstep(true)

	# Emit floor state transitions
	if on_floor_now != was_on_floor:
		Global.player_floor_state_changed.emit(on_floor_now)

	was_on_floor = on_floor_now

	# Crouch handling (with ceiling clearance check before standing up)
	_update_crouch(delta, on_floor_now)

	# Jump buffer handling
	if Input.is_action_just_pressed("jump"):
		jump_buffer_timer = JUMP_BUFFER_TIME
	elif jump_buffer_timer > 0.0:
		jump_buffer_timer = maxf(0.0, jump_buffer_timer - delta)

	if jump_buffer_timer > 0.0 and on_floor_now:
		velocity.y = jump_velocity
		jump_buffer_timer = 0.0
		on_floor_now = false
		if was_on_floor:
			was_on_floor = false
			Global.player_floor_state_changed.emit(false)

	# Speed state selection
	if is_crouching:
		handle_crouch_speed()
	elif Input.is_action_pressed("sprint"):
		handle_sprint()
	elif is_aiming:
		handle_aim_walk()
	else:
		handle_walk()

	# Input wish direction relative to camera yaw
	var input_dir := Input.get_vector("left", "right", "forward", "backward")
	var wish_dir := (camera_pivot.transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	# CS 1.6 / GoldSrc movement physics
	if on_floor_now:
		_apply_friction(delta, ground_friction)
		_accelerate(wish_dir, speed, ground_accel, delta)
	else:
		# Cap air wish speed for authentic smooth air strafing
		var air_wish := minf(speed, air_wish_speed_cap)
		_accelerate(wish_dir, air_wish, air_accel, delta)

	move_and_slide()

	# Head bob (gentle, stops when airborne or stationary)
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	var bob_amp := 0.0
	if is_on_floor() and horiz_speed > 0.25:
		if is_crouching:
			bob_amp = BOB_AMP_CROUCH
		elif is_sprinting:
			bob_amp = BOB_AMP_SPRINT
		else:
			bob_amp = BOB_AMP_WALK
		t_bob += horiz_speed * delta
	var target_bob := _headbob(t_bob, bob_amp)
	camera_holder.transform.origin = camera_holder.transform.origin.lerp(target_bob, minf(1.0, delta * 14.0))

	# Footstep audio
	_handle_footsteps(delta, horiz_speed)

	# Emit velocity for crosshair & weapon accuracy
	Global.player_velocity_changed.emit(velocity)


func _update_crouch(delta: float, on_floor_now: bool) -> void:
	var wants_crouch := Input.is_action_pressed("crouch")
	var new_crouching := is_crouching

	if wants_crouch:
		new_crouching = true
	elif is_crouching and _can_stand_up():
		new_crouching = false

	if new_crouching != is_crouching:
		is_crouching = new_crouching
		Global.player_crouch_changed.emit(is_crouching)

	var target_height := CROUCH_HEIGHT if is_crouching else STAND_HEIGHT
	var target_eye := CROUCH_EYE_HEIGHT if is_crouching else STAND_EYE_HEIGHT
	var lerp_t := minf(1.0, delta * crouch_transition_speed)

	current_height = lerpf(current_height, target_height, lerp_t)
	current_eye_height = lerpf(current_eye_height, target_eye, lerp_t)

	if collision_shape and collision_shape.shape is CapsuleShape3D:
		var capsule := collision_shape.shape as CapsuleShape3D
		capsule.height = current_height
		# Keep feet firmly planted on floor; tuck softly when airborne
		var target_col_y := current_height * 0.5
		if not on_floor_now and is_crouching:
			target_col_y = STAND_HEIGHT - current_height * 0.5
		collision_shape.position.y = lerpf(collision_shape.position.y, target_col_y, lerp_t)

	camera_pivot.position.y = current_eye_height


func _can_stand_up() -> bool:
	if not _stand_check_shape:
		return true
	var space_state := get_world_3d().direct_space_state
	if not space_state:
		return true
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _stand_check_shape
	params.collision_mask = 1
	params.exclude = [get_rid()]
	params.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, STAND_HEIGHT * 0.5 + 0.02, 0.0))
	var hits := space_state.intersect_shape(params, 1)
	return hits.is_empty()


func _apply_friction(delta: float, friction: float) -> void:
	var horiz_vel := Vector3(velocity.x, 0.0, velocity.z)
	var speed_mag := horiz_vel.length()
	if speed_mag < 0.01:
		velocity.x = 0.0
		velocity.z = 0.0
		return
	var control := maxf(speed_mag, stop_speed)
	var drop := control * friction * delta
	var new_speed := maxf(speed_mag - drop, 0.0) / speed_mag
	velocity.x *= new_speed
	velocity.z *= new_speed


func _accelerate(wish_dir: Vector3, wish_speed: float, accel: float, delta: float) -> void:
	if wish_dir.length_squared() == 0.0 or wish_speed <= 0.0:
		return
	var current_speed := Vector3(velocity.x, 0.0, velocity.z).dot(wish_dir)
	var add_speed := wish_speed - current_speed
	if add_speed <= 0.0:
		return
	var accel_speed := minf(accel * wish_speed * delta, add_speed)
	velocity.x += accel_speed * wish_dir.x
	velocity.z += accel_speed * wish_dir.z


func _handle_footsteps(delta: float, horiz_speed: float) -> void:
	if is_on_floor() and horiz_speed > 0.2:
		footstep_timer -= delta
		if footstep_timer <= 0.0:
			var interval := FOOTSTEP_INTERVAL_WALK
			if is_crouching:
				interval = FOOTSTEP_INTERVAL_CROUCH
			elif is_sprinting:
				interval = FOOTSTEP_INTERVAL_SPRINT
			footstep_timer = interval
			if audio_manager:
				audio_manager.play_footstep(false)
	else:
		footstep_timer = 0.0


func _set_sprinting(value: bool) -> void:
	if is_sprinting != value:
		is_sprinting = value
		Global.player_sprinting_changed.emit(is_sprinting)


func handle_walk() -> void:
	speed = walk_speed
	_set_sprinting(false)


func handle_aim_walk() -> void:
	speed = aim_speed
	_set_sprinting(false)


func handle_crouch_speed() -> void:
	speed = crouch_speed
	_set_sprinting(false)


func handle_sprint() -> void:
	if is_aiming or is_crouching:
		handle_walk()
		return
	speed = sprint_speed
	_set_sprinting(true)


func _on_aim_mode_changed(aim_mode: bool) -> void:
	is_aiming = aim_mode
	if aim_mode and is_sprinting:
		handle_walk()


func _headbob(time: float, amp: float) -> Vector3:
	var pos := Vector3.ZERO
	pos.y = sin(time * BOB_FREQ) * amp
	pos.x = cos(time * BOB_FREQ * 0.5) * amp
	return pos


func flash_damage() -> void:
	if not _damage_flash:
		var layer := CanvasLayer.new()
		layer.layer = 20
		add_child(layer)
		_damage_flash = ColorRect.new()
		_damage_flash.color = Color(1.0, 0.025, 0.015, 0.0)
		_damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_damage_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer.add_child(_damage_flash)
	if _damage_flash_tween and _damage_flash_tween.is_running():
		_damage_flash_tween.kill()
	_damage_flash.color.a = 0.3
	_damage_flash_tween = create_tween()
	_damage_flash_tween.tween_property(_damage_flash, "color:a", 0.0, 0.28)


func get_damage(damage: float, direction: Vector3, is_enemy_damage: bool = false) -> void:
	if not is_alive:
		return
	current_health -= damage
	if current_health <= 0.0:
		current_health = 0.0
		is_alive = false
		Global.player_dead.emit()
	else:
		velocity += direction * HIT_STAGGER
	Global.player_health_changed.emit(-damage, current_health, MAX_HEALTH, is_enemy_damage)
