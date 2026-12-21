extends Node3D

@export var fire_area_scene: PackedScene
@export var gravity: float = -18.5
@export var max_fuse_time: float = 2.8
@export var max_wall_bounces: int = 3
@export var bounce_restitution: float = 0.42
@export var bounce_damping: float = 0.78

const HIT_MASK: int = 7 # World props (1), enemy bones (2), CSG/barrels (3)

var velocity: Vector3 = Vector3.ZERO
var _thrower: Node3D
var _elapsed: float = 0.0
var _bounces: int = 0
var _exploded: bool = false


func launch(initial_velocity: Vector3, thrower: Node3D = null) -> void:
	velocity = initial_velocity
	_thrower = thrower


func _physics_process(delta: float) -> void:
	if _exploded:
		return

	_elapsed += delta
	velocity.y += gravity * delta

	var start := global_position
	var end := start + velocity * delta

	# Spin bottle end-over-end while flying
	rotate_object_local(Vector3.RIGHT, 11.0 * delta)
	rotate_object_local(Vector3.FORWARD, 3.2 * delta)

	var space_state := get_world_3d().direct_space_state
	if space_state:
		var exclude: Array[RID] = []
		if _elapsed < 0.15 and _thrower is CollisionObject3D:
			exclude.append((_thrower as CollisionObject3D).get_rid())

		var query := PhysicsRayQueryParameters3D.create(start, end, HIT_MASK, exclude)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space_state.intersect_ray(query)

		if not hit.is_empty():
			var hit_pos: Vector3 = hit["position"]
			var hit_normal: Vector3 = hit["normal"]
			var collider: Object = hit["collider"]

			# Direct hit on enemy or exploding barrel shatters immediately!
			var hit_actor := false
			if collider is Node:
				hit_actor = collider.is_in_group("character") or (collider is PhysicalBone3D) or collider.has_method("get_damage")

			if hit_actor and not (collider == _thrower):
				if collider.has_method("get_damage"):
					var impact_dir := velocity.normalized()
					collider.get_damage(25.0, impact_dir)
				_shatter(hit_pos, hit_normal)
				return

			# Floor / gentle slope -> shatter into burning Molotov fire patch!
			if hit_normal.y >= 0.55 or _bounces >= max_wall_bounces:
				_shatter(hit_pos, hit_normal)
				return

			# Steep wall -> bank/bounce like CS Molotov!
			_bounces += 1
			global_position = hit_pos + hit_normal * 0.08
			var reflected := velocity.bounce(hit_normal)
			velocity = Vector3(
				reflected.x * bounce_damping,
				reflected.y * bounce_restitution,
				reflected.z * bounce_damping
			)
			return

	global_position = end

	if _elapsed >= max_fuse_time:
		_shatter(global_position, Vector3.UP)


func _shatter(impact_pos: Vector3, impact_normal: Vector3) -> void:
	if _exploded:
		return
	_exploded = true

	var spawn_pos := impact_pos + impact_normal * 0.03

	# Snap downward to ground if shattered mid-air (e.g. direct hit on zombie or max fuse)
	if impact_normal.y < 0.55:
		var space_state := get_world_3d().direct_space_state
		if space_state:
			var down_query := PhysicsRayQueryParameters3D.create(
				impact_pos + Vector3.UP * 0.25,
				impact_pos + Vector3.DOWN * 8.0,
				5 # static world + CSG ground (layers 1 & 3)
			)
			down_query.collide_with_areas = false
			var floor_hit := space_state.intersect_ray(down_query)
			if not floor_hit.is_empty():
				spawn_pos = floor_hit["position"] + Vector3.UP * 0.02

	if fire_area_scene:
		var fire := fire_area_scene.instantiate() as Node3D
		var scene_root: Node = get_tree().current_scene if get_tree().current_scene else get_tree().root
		scene_root.add_child(fire)
		fire.global_position = spawn_pos

	queue_free()
