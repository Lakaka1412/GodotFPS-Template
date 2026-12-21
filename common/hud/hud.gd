extends Control

@onready var enemies_label: Label = $EnemiesLabel
@onready var bullets_label: Label = $BulletsLabel
@onready var health_bar: ProgressBar = $HealthBar

var weapons_manager = null
var _slot_labels: Dictionary = {}
var _extra_weapon_label: Label
var _crouch_badge: Label


func _ready() -> void:
	Global.bullets_changed.connect(_on_bullets_changed)
	Global.player_health_changed.connect(_on_player_health_changed)
	Global.enemy_count_changed.connect(_on_enemy_count_changed)
	Global.weapon_switched.connect(_on_weapon_switched)
	Global.player_crouch_changed.connect(_on_player_crouch_changed)

	_build_cs_hud_strip()

	if Global.player:
		weapons_manager = Global.player.get_node_or_null("WeaponsManager")

	_on_bullets_changed()
	_on_enemy_count_changed(Global.enemies_killed)
	_refresh_slot_highlights()


func _build_cs_hud_strip() -> void:
	var slot_bar := HBoxContainer.new()
	slot_bar.name = "WeaponSlotBar"
	slot_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	slot_bar.add_theme_constant_override("separation", 14)
	slot_bar.anchor_left = 0.5
	slot_bar.anchor_right = 0.5
	slot_bar.anchor_top = 1.0
	slot_bar.anchor_bottom = 1.0
	slot_bar.offset_left = -360.0
	slot_bar.offset_right = 360.0
	slot_bar.offset_top = -54.0
	slot_bar.offset_bottom = -18.0
	add_child(slot_bar)

	var slots := [
		[1, "[1] RIFLE"],
		[2, "[2] PISTOL"],
		[3, "[3] KNIFE"],
		[4, "[4] MOLOTOV"],
	]
	for entry in slots:
		var slot_id: int = entry[0]
		var lbl := Label.new()
		lbl.text = entry[1]
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.add_theme_font_size_override("font_size", 20)
		lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		lbl.add_theme_constant_override("outline_size", 4)
		slot_bar.add_child(lbl)
		_slot_labels[slot_id] = lbl

	_extra_weapon_label = Label.new()
	_extra_weapon_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_extra_weapon_label.add_theme_font_size_override("font_size", 20)
	_extra_weapon_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.35, 1.0))
	_extra_weapon_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_extra_weapon_label.add_theme_constant_override("outline_size", 4)
	_extra_weapon_label.visible = false
	slot_bar.add_child(_extra_weapon_label)

	_crouch_badge = Label.new()
	_crouch_badge.name = "CrouchBadge"
	_crouch_badge.text = "[CROUCH]"
	_crouch_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crouch_badge.anchor_left = 0.0
	_crouch_badge.anchor_right = 0.0
	_crouch_badge.anchor_top = 1.0
	_crouch_badge.anchor_bottom = 1.0
	_crouch_badge.offset_left = 72.0
	_crouch_badge.offset_top = -54.0
	_crouch_badge.offset_right = 240.0
	_crouch_badge.offset_bottom = -18.0
	_crouch_badge.add_theme_font_size_override("font_size", 20)
	_crouch_badge.add_theme_color_override("font_color", Color(0.35, 1.0, 0.55, 0.95))
	_crouch_badge.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_crouch_badge.add_theme_constant_override("outline_size", 4)
	_crouch_badge.visible = false
	add_child(_crouch_badge)


func _ensure_weapons_manager() -> void:
	if not weapons_manager and Global.player:
		weapons_manager = Global.player.get_node_or_null("WeaponsManager")


func _on_weapon_switched(_weapon: Node3D) -> void:
	_ensure_weapons_manager()
	_refresh_slot_highlights()
	_on_bullets_changed()


func _refresh_slot_highlights() -> void:
	_ensure_weapons_manager()
	var active_slot := -1
	var active_name := ""
	if weapons_manager and weapons_manager.current_weapon:
		active_slot = weapons_manager.current_weapon.weapon_slot
		active_name = weapons_manager.current_weapon.weapon_display_name

	for slot_id in _slot_labels:
		var lbl: Label = _slot_labels[slot_id]
		var is_active: bool = (slot_id == active_slot)
		var is_empty_molotov: bool = (slot_id == 4 and Bullets._get_ammo(Bullets.AmmoType.MOLOTOV) <= 0)
		if is_active:
			lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.35, 1.0))
		elif is_empty_molotov:
			lbl.add_theme_color_override("font_color", Color(0.6, 0.45, 0.45, 0.5))
		else:
			lbl.add_theme_color_override("font_color", Color(0.88, 0.9, 0.88, 0.62))

	if _extra_weapon_label:
		if active_slot == 0 and active_name != "":
			_extra_weapon_label.text = str("[*] ", active_name)
			_extra_weapon_label.visible = true
		else:
			_extra_weapon_label.visible = false


func _on_player_crouch_changed(crouching: bool) -> void:
	if _crouch_badge:
		_crouch_badge.visible = crouching


func _on_bullets_changed() -> void:
	_ensure_weapons_manager()
	_refresh_slot_highlights()

	if not weapons_manager or not weapons_manager.current_weapon:
		bullets_label.text = "AMMO: --/--"
		return

	var w = weapons_manager.current_weapon
	if w.is_reloading:
		bullets_label.text = "RELOADING..."
		return

	var current_mag = weapons_manager.get_current_mag()
	var current_ammo = weapons_manager.get_current_ammo()

	if current_ammo == -1:
		if w.reload_required:
			bullets_label.text = str("AMMO: ", current_mag, "/∞")
		else:
			bullets_label.text = "AMMO: ∞"
	else:
		if w.reload_required:
			bullets_label.text = str("AMMO: ", current_mag, "/", current_ammo)
		else:
			bullets_label.text = str("AMMO: ", current_ammo)


func _on_enemy_count_changed(count: int) -> void:
	enemies_label.text = str("ENEMIES KILLED: ", count)


func _on_player_health_changed(_health_change: float, current_health: float, max_health: float, _is_enemy_damage: bool) -> void:
	update_health_bar(current_health, max_health)


func update_health_bar(current_health, max_health) -> void:
	health_bar.value = current_health
	health_bar.max_value = max_health
