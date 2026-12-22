extends Node3D
## Megastructure demo: fly through a streamed structure with placeholder parts.
##
## Keys (also shown on screen):
##   WASD / E Q / Shift / mouse wheel / hold RMB or Tab to look   fly the camera
##   G  generate a new random seed     Enter  regenerate the current seed
##   [ ]  previous / next seed         M  switch grid dungeon / ring maze
##   T  jump to the next cavern on the route to the core
##   Y  jump outside the entrance      X  noclip
##   1  complete the next shut gate's objective
##   K  count a kill where the camera is
##   P  print the map                  H  hide / show the HUD
##
## Command line: -- --seed 99 --ring --shots <folder>
## (--shots renders a few views to PNG files and quits; used for checking.)

## Scene layout (all regular nodes, edit them in the scene):
##   WorldEnvironment, Sun   lighting and fog
##   MegaStructure           the generator (select it and press Generate Preview to see it in the editor)
##   FlyCamera               the free-fly camera

@onready var objStructure: MegaStructure = $MegaStructure
@onready var objCamera: MegaFlyCamera = $FlyCamera
var nodHud: Label
var nodHelp: Label
var _intRouteIndex: int = 0
var _strShotsFolder: String = ""


func _ready() -> void:
	var strArgumentArray := OS.get_cmdline_user_args()
	if objStructure.objSettings == null:
		objStructure.objSettings = MegaSettings.new()
	var intStartSeed := objStructure.intStructureSeed
	for intIndex in strArgumentArray.size():
		match strArgumentArray[intIndex]:
			"--seed":
				intStartSeed = int(strArgumentArray[intIndex + 1])
			"--ring":
				objStructure.objSettings.intLayoutMode = MegaSettings.LayoutMode.RING_MAZE
			"--shots":
				_strShotsFolder = strArgumentArray[intIndex + 1]
	objStructure.bolGenerateOnReady = false
	objStructure.strFocusPath = objStructure.get_path_to(objCamera)
	objStructure.substructure_anchor.connect(_on_substructure_anchor)
	objStructure.kill_zone_loaded.connect(func(intRoom: int, intGate: int, intNeed: int, _objChunk: MegaChunk) -> void:
		print("[Demo] kill zone for gate %d loaded in cavern %d: spawn %d enemies here" % [intGate, intRoom, intNeed]))
	_make_hud()
	_generate(intStartSeed)
	if _strShotsFolder != "":
		_take_shots.call_deferred()


func _make_hud() -> void:
	var nodLayer := CanvasLayer.new()
	add_child(nodLayer)
	nodHud = Label.new()
	nodHud.position = Vector2(16, 12)
	nodHud.add_theme_font_size_override("font_size", 15)
	nodHud.add_theme_color_override("font_outline_color", Color.BLACK)
	nodHud.add_theme_constant_override("outline_size", 4)
	nodLayer.add_child(nodHud)
	nodHelp = Label.new()
	nodHelp.anchor_top = 1.0
	nodHelp.anchor_bottom = 1.0
	nodHelp.offset_left = 16
	nodHelp.offset_top = -64
	nodHelp.add_theme_font_size_override("font_size", 13)
	nodHelp.add_theme_color_override("font_outline_color", Color.BLACK)
	nodHelp.add_theme_constant_override("outline_size", 4)
	nodHelp.text = "WASD move  E/Q up/down  hold RMB or Tab to look  Shift boost  wheel speed  X noclip\n" + \
			"G new seed  Enter regenerate  [ ] prev/next seed  M grid/ring  T next cavern on route  Y outside  1 finish next gate  K kill here  P map  H hud"
	nodLayer.add_child(nodHelp)


func _generate(intNewSeed: int) -> void:
	objStructure.generate(intNewSeed)
	_intRouteIndex = 0
	objCamera.set_view(objStructure.get_start_transform())


func _process(_fltDelta: float) -> void:
	if nodHud.visible:
		nodHud.text = objStructure.progress_text() + "Camera speed %.0f m/s (cruise %.0f)%s   %d fps" % [
				objCamera.velocity.length(), objCamera.fltCruiseSpeed, "  NOCLIP" if objCamera.bolNoclip else "",
				Engine.get_frames_per_second()]


func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey) or not (objEvent as InputEventKey).pressed or (objEvent as InputEventKey).echo:
		return
	match (objEvent as InputEventKey).keycode:
		KEY_G:
			_generate(randi() % 1000000)
		KEY_ENTER, KEY_KP_ENTER:
			_generate(objStructure.intStructureSeed)
		KEY_BRACKETLEFT:
			_generate(maxi(objStructure.intStructureSeed - 1, 0))
		KEY_BRACKETRIGHT:
			_generate(objStructure.intStructureSeed + 1)
		KEY_M:
			var objSettings := objStructure.objSettings
			objSettings.intLayoutMode = MegaSettings.LayoutMode.RING_MAZE \
					if objSettings.intLayoutMode == MegaSettings.LayoutMode.GRID_DUNGEON else MegaSettings.LayoutMode.GRID_DUNGEON
			_generate(objStructure.intStructureSeed)
		KEY_T:
			_jump_along_route()
		KEY_Y:
			objCamera.set_view(objStructure.get_entry_transform(objStructure.objLayout.objLinkArray[0].fltRadius * 6.0))
		KEY_1:
			for dicGate in objStructure.objLayout.dicGateArray:
				if not objStructure.objObjectives.is_open(dicGate.id):
					objStructure.objObjectives.open_gate(dicGate.id)
					break
		KEY_K:
			if not objStructure.report_kill(objCamera.global_position):
				print("[Demo] kill not counted (no shut kill-count gate objective in this cavern)")
		KEY_P:
			print(objStructure.objLayout.ascii_map())
		KEY_H:
			nodHud.visible = not nodHud.visible
			nodHelp.visible = nodHud.visible


func _jump_along_route() -> void:
	var intRouteRoomArray := objStructure.objLayout.intMainPathArray
	_intRouteIndex = (_intRouteIndex + 1) % intRouteRoomArray.size()
	var objRoom := objStructure.objLayout.objRoomArray[intRouteRoomArray[_intRouteIndex]]
	var vc3Position := objStructure.to_global(objRoom.vc3Center + Vector3(0.0, objRoom.vc3Half.y * 0.3, 0.0))
	var vc3LookAt := objStructure.to_global(objRoom.vc3Center)
	if _intRouteIndex + 1 < intRouteRoomArray.size():
		vc3LookAt = objStructure.to_global(objStructure.objLayout.objRoomArray[intRouteRoomArray[_intRouteIndex + 1]].vc3Center)
	objCamera.set_view(Transform3D(Basis.looking_at((vc3LookAt - vc3Position).normalized(), Vector3.UP), vc3Position))
	print("[Demo] jumped to cavern %d (%d of %d on the route)" % [objRoom.intId, _intRouteIndex + 1, intRouteRoomArray.size()])


## Example of hooking your own generators into the anchors.
func _on_substructure_anchor(intRoomId: int, nodAnchor: Marker3D, fltRadius: float) -> void:
	print("[Demo] substructure anchor in cavern %d, radius %.0f m, %s" % [intRoomId, fltRadius, nodAnchor.get_meta("tether")])


# ------------------------------------------------------------------ shots ----

func _wait_ready(intMaxFrames: int) -> void:
	for intIndex in intMaxFrames:
		await get_tree().process_frame
		if objStructure.bolInitialLoadDone and not objStructure.busy():
			break
	for intIndex in 12:
		await get_tree().process_frame


func _shot(strName: String) -> void:
	await RenderingServer.frame_post_draw
	var resShot := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_strShotsFolder)
	resShot.save_png(_strShotsFolder.path_join(strName + ".png"))
	print("[Demo] saved shot ", strName)


func _view(vc3PositionLocal: Vector3, vc3LookLocal: Vector3) -> void:
	var vc3Position := objStructure.to_global(vc3PositionLocal)
	var vc3LookAt := objStructure.to_global(vc3LookLocal)
	objCamera.set_view(Transform3D(Basis.looking_at((vc3LookAt - vc3Position).normalized(), Vector3.UP), vc3Position))


func _take_shots() -> void:
	nodHud.visible = true
	var objLayout := objStructure.objLayout
	await _wait_ready(600)
	await _shot("01_start_cavern")
	var objStartRoom := objLayout.objRoomArray[objLayout.intStartRoom]
	_view(objStartRoom.vc3Center + objStartRoom.vc3Half * Vector3(-0.8, 0.6, -0.8), objStartRoom.vc3Center)
	await _wait_ready(300)
	nodHud.visible = false
	nodHelp.visible = false
	await _shot("02_start_corner")
	# Inside a tube, looking along it.
	var objTube: MegaLinkData = null
	for objLink in objLayout.objLinkArray:
		if objLink.intRoomA >= 0 and objLink.bolWinding and objLink.vc3ViaArray.is_empty():
			objTube = objLink
			break
	if objTube == null:
		objTube = objLayout.objLinkArray[0]
	var intViewIndex := objTube.vc3PathArray.size() / 3
	_view(objTube.vc3PathArray[intViewIndex], objTube.vc3PathArray[mini(intViewIndex + 3, objTube.vc3PathArray.size() - 1)])
	await _wait_ready(300)
	await _shot("03_tube")
	# Core.
	var objCore := objLayout.objRoomArray[objLayout.intCoreRoom]
	_view(objCore.vc3Center + objCore.vc3Half * Vector3(0.85, 0.5, 0.85), objCore.vc3Center - objCore.vc3Half * Vector3(0.3, 0.3, 0.3))
	await _wait_ready(600)
	await _shot("04_core")
	# A gate.
	if not objLayout.dicGateArray.is_empty():
		var objGateLink: MegaLinkData = objLayout.objLinkArray[objLayout.dicGateArray[0].links[0]]
		var intPointCount := objGateLink.vc3PathArray.size()
		var intFromIndex := 1 if objGateLink.bolGateNearA else intPointCount - 2
		var intToIndex := mini(intFromIndex + 3, intPointCount - 1) if objGateLink.bolGateNearA else maxi(intFromIndex - 3, 0)
		var vc3ViewPoint := objGateLink.vc3PathArray[0] - objGateLink.vc3NormalA * objGateLink.fltRadius * 4.0 if objGateLink.bolGateNearA else objGateLink.vc3PathArray[intPointCount - 1] - objGateLink.vc3NormalB * objGateLink.fltRadius * 4.0
		_view(vc3ViewPoint, objGateLink.vc3PathArray[intToIndex])
		await _wait_ready(300)
		await _shot("05_gate")
	# Outside.
	objCamera.set_view(objStructure.get_entry_transform(objLayout.objHull.size.length() * 0.18))
	var vc3OutsidePosition: Vector3 = objCamera.global_position + Vector3.UP * objLayout.objHull.size.y * 0.5
	objCamera.set_view(Transform3D(Basis.looking_at((objStructure.to_global(objLayout.objHull.get_center()) - vc3OutsidePosition).normalized(), Vector3.UP), vc3OutsidePosition))
	await _wait_ready(200)
	await _shot("06_exterior")
	get_tree().quit()
