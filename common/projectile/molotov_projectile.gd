extends RigidBody3D

@export var fire_area_scene: PackedScene
@export var max_fuse_time: float = 2.8
@export var floor_normal_y: float = 0.7071068

var _thrower: Node3D
var _elapsed := 0.0
var _shattered := false

func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)

func launch(initial_velocity: Vector3, thrower: Node3D = null) -> void:
	_thrower = thrower
	linear_velocity = initial_velocity

func _physics_process(delta: float) -> void:
	_elapsed += delta
	rotate_object_local(Vector3.RIGHT, 9.0 * delta)
	if _elapsed >= max_fuse_time:
		_shatter(global_position, Vector3.UP)

func _on_body_entered(body: Node) -> void:
	if _shattered or body == _thrower:
		return
	# Floor and shallow slopes break the bottle; near-vertical surfaces let the
	# physics body's bounce material deflect it naturally.
	for i in range(get_contact_count()):
		var normal := (global_transform.basis * get_contact_local_normal(i)).normalized()
		if normal.y >= floor_normal_y:
			_shatter(get_contact_collider_position(i), normal)
			return

func _shatter(position: Vector3, _normal: Vector3) -> void:
	if _shattered:
		return
	_shattered = true
	if fire_area_scene:
		var fire := fire_area_scene.instantiate() as Node3D
		var root := get_tree().current_scene if get_tree().current_scene else get_tree().root
		root.add_child(fire)
		fire.global_position = position + Vector3.UP * 0.03
	queue_free()
