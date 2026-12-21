extends Node3D

# Camera shake (applied on MainCamera so it NEVER fights player mouse look!)
@export var shake_intensity: float = 0.008
@export var shake_recovery_speed: float = 18.0
@export var recoil_recovery_speed: float = 11.0
@export var max_recoil_pitch_deg: float = 6.5
@export var max_recoil_yaw_deg: float = 4.0

var shake_offset_rad: Vector3 = Vector3.ZERO
var recoil_offset_rad: Vector3 = Vector3.ZERO

# FOV management
const BASE_FOV: float = 75.0
const SPRINT_FOV: float = 84.0
var target_fov: float = BASE_FOV
var is_sprinting: bool = false
var is_aiming: bool = false
var weapon_aim_fov: float = 60.0

@onready var camera_holder: Node3D = $CameraHolder
@onready var main_camera: Camera3D = %MainCamera


func _ready() -> void:
	Global.camera_shake.connect(_on_camera_shake)
	Global.camera_recoil_kick.connect(_on_camera_recoil_kick)
	Global.active_camera_fov_changed.connect(_on_weapon_aim_fov_changed)
	Global.player_sprinting_changed.connect(_on_player_sprinting_changed)
	Global.aim_mode_changed.connect(_on_aim_mode_changed)


func _process(delta: float) -> void:
	# Smoothly interpolate camera FOV
	main_camera.fov = lerpf(main_camera.fov, target_fov, minf(1.0, delta * 10.0))

	# Smoothly decay recoil punch & micro shake back to zero
	recoil_offset_rad = recoil_offset_rad.lerp(Vector3.ZERO, minf(1.0, delta * recoil_recovery_speed))
	shake_offset_rad = shake_offset_rad.lerp(Vector3.ZERO, minf(1.0, delta * shake_recovery_speed))

	# Applied strictly to MainCamera so CameraHolder remains pure mouse look
	main_camera.rotation = recoil_offset_rad + shake_offset_rad


func _on_weapon_aim_fov_changed(fov_angle: float) -> void:
	weapon_aim_fov = fov_angle
	_update_target_fov()


func _on_player_sprinting_changed(sprinting: bool) -> void:
	is_sprinting = sprinting
	_update_target_fov()


func _on_aim_mode_changed(aim_mode: bool) -> void:
	is_aiming = aim_mode
	_update_target_fov()


func _update_target_fov() -> void:
	if is_aiming:
		target_fov = weapon_aim_fov
	elif is_sprinting:
		target_fov = SPRINT_FOV
	else:
		target_fov = BASE_FOV


func _on_camera_shake() -> void:
	shake_offset_rad += Vector3(
		randf_range(-shake_intensity, shake_intensity),
		randf_range(-shake_intensity, shake_intensity),
		randf_range(-shake_intensity * 0.5, shake_intensity * 0.5)
	)


func _on_camera_recoil_kick(pitch_deg: float, yaw_deg: float, kick_scale: float) -> void:
	var target_pitch := clampf(deg_to_rad(maxf(pitch_deg, 0.35) * kick_scale), -deg_to_rad(max_recoil_pitch_deg), deg_to_rad(max_recoil_pitch_deg))
	var target_yaw := clampf(deg_to_rad(-yaw_deg * kick_scale), -deg_to_rad(max_recoil_yaw_deg), deg_to_rad(max_recoil_yaw_deg))
	var roll := deg_to_rad(randf_range(-0.18, 0.18) * kick_scale)
	# Punch upward cleanly on both first shot and sustained spray
	recoil_offset_rad.x = clampf(maxf(recoil_offset_rad.x + deg_to_rad(0.42 * kick_scale), target_pitch), -deg_to_rad(max_recoil_pitch_deg), deg_to_rad(max_recoil_pitch_deg))
	recoil_offset_rad.y = clampf(lerpf(recoil_offset_rad.y, target_yaw, 0.65), -deg_to_rad(max_recoil_yaw_deg), deg_to_rad(max_recoil_yaw_deg))
	recoil_offset_rad.z = clampf(recoil_offset_rad.z + roll, -deg_to_rad(1.2), deg_to_rad(1.2))
