extends Control

# Dynamic CS 1.6 crosshair elements
@onready var crosshair_top: ColorRect = $CrosshairTop
@onready var crosshair_bottom: ColorRect = $CrosshairBottom
@onready var crosshair_left: ColorRect = $CrosshairLeft
@onready var crosshair_right: ColorRect = $CrosshairRight
@onready var crosshair_center: ColorRect = $CrosshairCenter

# Classic Counter-Strike 1.6 styling
const LINE_WIDTH: float = 2.0
const LINE_LENGTH: float = 11.0
const CENTER_DOT_SIZE: float = 2.0
const OUTLINE_THICKNESS: float = 1.0

const COLOR_CS_GREEN := Color(0.2, 1.0, 0.35, 0.94)
const COLOR_CS_CROUCH := Color(0.35, 1.0, 0.55, 0.98)
const COLOR_THROWABLE := Color(1.0, 0.62, 0.16, 0.92)
const COLOR_OUTLINE := Color(0.0, 0.0, 0.0, 0.62)

# Gap mapping from live weapon accuracy angle (degrees)
const BASE_GAP_STAND: float = 4.5
const BASE_GAP_CROUCH: float = 2.5
const MELEE_GAP: float = 4.0
const THROWABLE_GAP_STAND: float = 10.0
const THROWABLE_GAP_CROUCH: float = 7.0
const MIN_SPREAD: float = 2.5
const MAX_SPREAD: float = 68.0
const SPREAD_PIXEL_SCALE: float = 0.72
const REFERENCE_FOV_DEG: float = 75.0

var current_spread: float = BASE_GAP_STAND
var target_spread: float = BASE_GAP_STAND
var kick_impulse: float = 0.0

var is_aiming: bool = false
var is_crouching: bool = false
var weapon_allow_aim: bool = true
var weapon_kind: String = "gun"

var _outlines: Dictionary = {}


func _ready() -> void:
	Global.aim_mode_changed.connect(_on_aim_mode_changed)
	Global.weapon_spread_updated.connect(_on_weapon_spread_updated)
	Global.camera_recoil_kick.connect(_on_camera_recoil_kick)
	Global.weapon_switched.connect(_on_weapon_switched)
	resized.connect(_update_crosshair_positions)

	_setup_styles()
	if Global.player:
		var wm := Global.player.get_node_or_null("WeaponsManager")
		if wm and wm.current_weapon:
			_on_weapon_switched(wm.current_weapon)
			_on_weapon_spread_updated(
				wm.current_weapon.get_current_spread_deg(),
				bool(Global.player.get("is_crouching")),
				bool(wm.current_weapon.is_aimed),
				wm.current_weapon.get_weapon_kind()
			)
	_update_visibility()
	_update_crosshair_positions()


func _setup_styles() -> void:
	var parts: Array[ColorRect] = [
		crosshair_top,
		crosshair_bottom,
		crosshair_left,
		crosshair_right,
		crosshair_center,
	]
	for part in parts:
		part.color = COLOR_CS_GREEN
		var outline := ColorRect.new()
		outline.color = COLOR_OUTLINE
		outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(outline)
		move_child(outline, 0) # Render outline behind crisp colored lines
		_outlines[part] = outline


func _process(delta: float) -> void:
	kick_impulse = lerpf(kick_impulse, 0.0, minf(1.0, delta * 14.0))
	var desired := clampf(target_spread + kick_impulse, MIN_SPREAD, MAX_SPREAD)
	var interp_speed := 18.0 if desired > current_spread else 12.0
	current_spread = lerpf(current_spread, desired, minf(1.0, delta * interp_speed))
	_update_crosshair_positions()


func _on_weapon_spread_updated(spread_deg: float, crouching: bool, aiming: bool, kind: String) -> void:
	is_crouching = crouching
	is_aiming = aiming
	weapon_kind = kind

	match weapon_kind:
		"melee":
			target_spread = MELEE_GAP
		"throwable":
			target_spread = THROWABLE_GAP_CROUCH if is_crouching else THROWABLE_GAP_STAND
		_:
			var view_h := maxf(1.0, size.y)
			var half_tan := tan(deg_to_rad(REFERENCE_FOV_DEG * 0.5))
			var spread_px := (tan(deg_to_rad(spread_deg)) / maxf(0.01, half_tan)) * (view_h * 0.5) * SPREAD_PIXEL_SCALE
			var base_gap := BASE_GAP_CROUCH if is_crouching else BASE_GAP_STAND
			target_spread = clampf(base_gap + spread_px, MIN_SPREAD, MAX_SPREAD)

	_update_colors()
	_update_visibility()


func _on_camera_recoil_kick(_pitch_deg: float, _yaw_deg: float, kick_scale: float) -> void:
	if weapon_kind == "gun":
		kick_impulse = minf(18.0, kick_impulse + 4.8 * kick_scale)


func _on_weapon_switched(weapon: Node3D) -> void:
	if weapon:
		weapon_allow_aim = weapon.allow_aim_mode
		if weapon.has_method("get_weapon_kind"):
			weapon_kind = weapon.get_weapon_kind()
	_update_colors()
	_update_visibility()


func _on_aim_mode_changed(aim_mode: bool) -> void:
	is_aiming = aim_mode
	_update_visibility()


func _update_colors() -> void:
	var c := COLOR_CS_GREEN
	if weapon_kind == "throwable":
		c = COLOR_THROWABLE
	elif is_crouching:
		c = COLOR_CS_CROUCH
	crosshair_top.color = c
	crosshair_bottom.color = c
	crosshair_left.color = c
	crosshair_right.color = c
	crosshair_center.color = c


func _update_visibility() -> void:
	var show_crosshair := not (is_aiming and weapon_allow_aim)
	var show_lines := show_crosshair
	var show_dot := show_crosshair and (weapon_kind != "melee")

	crosshair_top.visible = show_lines
	crosshair_bottom.visible = show_lines
	crosshair_left.visible = show_lines
	crosshair_right.visible = show_lines
	crosshair_center.visible = show_dot

	for part in _outlines:
		var outline: ColorRect = _outlines[part]
		outline.visible = part.visible


func _update_crosshair_positions() -> void:
	var center_x := size.x * 0.5
	var center_y := size.y * 0.5
	var length := 7.5 if weapon_kind == "melee" else (9.0 if is_crouching else LINE_LENGTH)

	# Top line
	crosshair_top.position = Vector2(center_x - LINE_WIDTH * 0.5, center_y - current_spread - length)
	crosshair_top.size = Vector2(LINE_WIDTH, length)

	# Bottom line
	crosshair_bottom.position = Vector2(center_x - LINE_WIDTH * 0.5, center_y + current_spread)
	crosshair_bottom.size = Vector2(LINE_WIDTH, length)

	# Left line
	crosshair_left.position = Vector2(center_x - current_spread - length, center_y - LINE_WIDTH * 0.5)
	crosshair_left.size = Vector2(length, LINE_WIDTH)

	# Right line
	crosshair_right.position = Vector2(center_x + current_spread, center_y - LINE_WIDTH * 0.5)
	crosshair_right.size = Vector2(length, LINE_WIDTH)

	# Center dot
	crosshair_center.position = Vector2(center_x - CENTER_DOT_SIZE * 0.5, center_y - CENTER_DOT_SIZE * 0.5)
	crosshair_center.size = Vector2(CENTER_DOT_SIZE, CENTER_DOT_SIZE)

	for part in _outlines:
		var rect: ColorRect = part
		var outline: ColorRect = _outlines[part]
		outline.position = rect.position - Vector2(OUTLINE_THICKNESS, OUTLINE_THICKNESS)
		outline.size = rect.size + Vector2(OUTLINE_THICKNESS * 2.0, OUTLINE_THICKNESS * 2.0)
