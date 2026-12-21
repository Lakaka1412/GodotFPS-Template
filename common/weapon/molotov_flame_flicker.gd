extends Node3D

@export var flame_core: Node3D
@export var flame_tip: Node3D
@export var flame_light: OmniLight3D

var _t: float = 0.0
var _base_core_scale: Vector3 = Vector3.ONE
var _base_tip_scale: Vector3 = Vector3.ONE
var _base_energy: float = 1.1


func _ready() -> void:
	if flame_core:
		_base_core_scale = flame_core.scale
	if flame_tip:
		_base_tip_scale = flame_tip.scale
	if flame_light:
		_base_energy = flame_light.light_energy


func _process(delta: float) -> void:
	_t += delta
	var pulse := 0.85 + 0.2 * sin(_t * 23.0) + 0.1 * sin(_t * 47.0 + 1.1)
	if flame_core:
		flame_core.scale = _base_core_scale * Vector3(0.92 + 0.12 * sin(_t * 31.0), pulse, 0.92 + 0.12 * cos(_t * 29.0))
	if flame_tip:
		flame_tip.scale = _base_tip_scale * Vector3(pulse * 0.95, 0.8 + 0.35 * absf(sin(_t * 19.0 + 0.4)), pulse * 0.95)
	if flame_light:
		flame_light.light_energy = _base_energy * pulse
