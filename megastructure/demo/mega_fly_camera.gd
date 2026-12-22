class_name MegaFlyCamera
extends CharacterBody3D
## First-person fly camera for testing the megastructure. It is a small
## collision sphere with a camera at its centre, in the "player" group so it
## picks up key items.
##
## W/S forward/back, A/D strafe, E/Q (or Space/Ctrl) up/down, Shift boost,
## mouse wheel changes speed. Hold right mouse to look, or press Tab to lock
## the mouse for look. X toggles collision (noclip).

@export var fltCruiseSpeed: float = 350.0
@export var fltBoostMultiplier: float = 5.0
@export var fltAccel: float = 4.0
@export var fltMouseSensitivity: float = 0.0025
@export var fltRadius: float = 20.0

var nodCamera: Camera3D
var bolNoclip: bool = false
var _fltYaw: float = 0.0
var _fltPitch: float = 0.0
var _bolHoldLook: bool = false
var _bolLockedLook: bool = false
var _nodCollision: CollisionShape3D


func _ready() -> void:
	add_to_group(&"player")
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1
	var resSphere := SphereShape3D.new()
	resSphere.radius = fltRadius
	_nodCollision = CollisionShape3D.new()
	_nodCollision.shape = resSphere
	add_child(_nodCollision)
	nodCamera = Camera3D.new()
	nodCamera.near = 0.5
	nodCamera.far = 40000.0
	nodCamera.fov = 75.0
	add_child(nodCamera)
	nodCamera.current = true


## Moves the camera to a transform (its -Z is the view direction).
func set_view(trnTransform: Transform3D) -> void:
	global_position = trnTransform.origin
	var vc3Forward := -trnTransform.basis.z
	_fltYaw = atan2(-vc3Forward.x, -vc3Forward.z)
	_fltPitch = asin(clampf(vc3Forward.y, -1.0, 1.0))
	velocity = Vector3.ZERO
	_apply_rotation()


func _update_mouse_mode() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if (_bolHoldLook or _bolLockedLook) else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(objEvent: InputEvent) -> void:
	if objEvent is InputEventMouseButton:
		var objMouseButton := objEvent as InputEventMouseButton
		if objMouseButton.button_index == MOUSE_BUTTON_RIGHT:
			_bolHoldLook = objMouseButton.pressed
			_update_mouse_mode()
		elif objMouseButton.pressed and objMouseButton.button_index == MOUSE_BUTTON_WHEEL_UP:
			fltCruiseSpeed = minf(fltCruiseSpeed * 1.2, 20000.0)
		elif objMouseButton.pressed and objMouseButton.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			fltCruiseSpeed = maxf(fltCruiseSpeed / 1.2, 5.0)
	elif objEvent is InputEventMouseMotion and (_bolHoldLook or _bolLockedLook):
		var objMouseMotion := objEvent as InputEventMouseMotion
		_fltYaw -= objMouseMotion.relative.x * fltMouseSensitivity
		_fltPitch = clampf(_fltPitch - objMouseMotion.relative.y * fltMouseSensitivity, -1.5, 1.5)
	elif objEvent is InputEventKey and (objEvent as InputEventKey).pressed and not (objEvent as InputEventKey).echo:
		match (objEvent as InputEventKey).keycode:
			KEY_TAB:
				_bolLockedLook = not _bolLockedLook
				_update_mouse_mode()
			KEY_ESCAPE:
				_bolLockedLook = false
				_update_mouse_mode()
			KEY_X:
				bolNoclip = not bolNoclip
				_nodCollision.disabled = bolNoclip
				print("[Demo] noclip ", "on" if bolNoclip else "off")


func _apply_rotation() -> void:
	basis = Basis.from_euler(Vector3(_fltPitch, _fltYaw, 0.0))


func _physics_process(fltDelta: float) -> void:
	_apply_rotation()
	var vc3Input := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): vc3Input.z -= 1.0
	if Input.is_key_pressed(KEY_S): vc3Input.z += 1.0
	if Input.is_key_pressed(KEY_A): vc3Input.x -= 1.0
	if Input.is_key_pressed(KEY_D): vc3Input.x += 1.0
	if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): vc3Input.y += 1.0
	if Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_CTRL): vc3Input.y -= 1.0
	var fltSpeed := fltCruiseSpeed * (fltBoostMultiplier if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	var vc3Target := basis * vc3Input.limit_length(1.0) * fltSpeed
	velocity = velocity.lerp(vc3Target, clampf(fltAccel * fltDelta, 0.0, 1.0))
	move_and_slide()
