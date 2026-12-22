class_name MegaFlyCamera
extends CharacterBody3D
## First-person fly camera for testing the megastructure. It is a small
## collision sphere with a camera at its centre, in the "player" group so it
## picks up key items.
##
## W/S forward/back, A/D strafe, E/Q (or Space/Ctrl) up/down, Shift boost,
## mouse wheel changes speed. Hold right mouse to look, or press Tab to lock
## the mouse for look. X toggles collision (noclip).

@export var cruise_speed: float = 350.0
@export var boost_multiplier: float = 5.0
@export var accel: float = 4.0
@export var mouse_sensitivity: float = 0.0025
@export var radius: float = 20.0

var camera: Camera3D
var noclip: bool = false
var _yaw: float = 0.0
var _pitch: float = 0.0
var _hold_look: bool = false
var _locked_look: bool = false
var _shape: CollisionShape3D


func _ready() -> void:
	add_to_group(&"player")
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	_shape = CollisionShape3D.new()
	_shape.shape = sphere
	add_child(_shape)
	camera = Camera3D.new()
	camera.near = 0.5
	camera.far = 40000.0
	camera.fov = 75.0
	add_child(camera)
	camera.current = true


## Moves the camera to a transform (its -Z is the view direction).
func set_view(xf: Transform3D) -> void:
	global_position = xf.origin
	var fwd := -xf.basis.z
	_yaw = atan2(-fwd.x, -fwd.z)
	_pitch = asin(clampf(fwd.y, -1.0, 1.0))
	velocity = Vector3.ZERO
	_apply_rotation()


func _update_mouse_mode() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if (_hold_look or _locked_look) else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_hold_look = mb.pressed
			_update_mouse_mode()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			cruise_speed = minf(cruise_speed * 1.2, 20000.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cruise_speed = maxf(cruise_speed / 1.2, 5.0)
	elif event is InputEventMouseMotion and (_hold_look or _locked_look):
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, -1.5, 1.5)
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		match (event as InputEventKey).keycode:
			KEY_TAB:
				_locked_look = not _locked_look
				_update_mouse_mode()
			KEY_ESCAPE:
				_locked_look = false
				_update_mouse_mode()
			KEY_X:
				noclip = not noclip
				_shape.disabled = noclip
				print("[Demo] noclip ", "on" if noclip else "off")


func _apply_rotation() -> void:
	basis = Basis.from_euler(Vector3(_pitch, _yaw, 0.0))


func _physics_process(delta: float) -> void:
	_apply_rotation()
	var input := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): input.z -= 1.0
	if Input.is_key_pressed(KEY_S): input.z += 1.0
	if Input.is_key_pressed(KEY_A): input.x -= 1.0
	if Input.is_key_pressed(KEY_D): input.x += 1.0
	if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): input.y += 1.0
	if Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_CTRL): input.y -= 1.0
	var speed := cruise_speed * (boost_multiplier if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	var target := basis * input.limit_length(1.0) * speed
	velocity = velocity.lerp(target, clampf(accel * delta, 0.0, 1.0))
	move_and_slide()
