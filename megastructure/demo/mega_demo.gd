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
##   MegaStructure           the generator (select it and tick Generate Preview to see it in the editor)
##   FlyCamera               the free-fly camera

@onready var structure: MegaStructure = $MegaStructure
@onready var ship: MegaFlyCamera = $FlyCamera
var hud: Label
var help: Label
var _route_index: int = 0
var _shots_dir: String = ""


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if structure.settings == null:
		structure.settings = MegaSettings.new()
	var start_seed := structure.structure_seed
	for i in args.size():
		match args[i]:
			"--seed":
				start_seed = int(args[i + 1])
			"--ring":
				structure.settings.layout_mode = MegaSettings.LayoutMode.RING_MAZE
			"--shots":
				_shots_dir = args[i + 1]
	structure.generate_on_ready = false
	structure.focus_path = structure.get_path_to(ship)
	structure.substructure_anchor.connect(_on_substructure_anchor)
	structure.kill_zone_loaded.connect(func(room: int, gate: int, need: int, _c: MegaChunk) -> void:
		print("[Demo] kill zone for gate %d loaded in cavern %d: spawn %d enemies here" % [gate, room, need]))
	_make_hud()
	_generate(start_seed)
	if _shots_dir != "":
		_take_shots.call_deferred()


func _make_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(16, 12)
	hud.add_theme_font_size_override("font_size", 15)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	help = Label.new()
	help.anchor_top = 1.0
	help.anchor_bottom = 1.0
	help.offset_left = 16
	help.offset_top = -64
	help.add_theme_font_size_override("font_size", 13)
	help.add_theme_color_override("font_outline_color", Color.BLACK)
	help.add_theme_constant_override("outline_size", 4)
	help.text = "WASD move  E/Q up/down  hold RMB or Tab to look  Shift boost  wheel speed  X noclip\n" + \
			"G new seed  Enter regenerate  [ ] prev/next seed  M grid/ring  T next cavern on route  Y outside  1 finish next gate  K kill here  P map  H hud"
	layer.add_child(help)


func _generate(new_seed: int) -> void:
	structure.generate(new_seed)
	_route_index = 0
	ship.set_view(structure.get_start_transform())


func _process(_delta: float) -> void:
	if hud.visible:
		hud.text = structure.progress_text() + "Camera speed %.0f m/s (cruise %.0f)%s   %d fps" % [
				ship.velocity.length(), ship.cruise_speed, "  NOCLIP" if ship.noclip else "",
				Engine.get_frames_per_second()]


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not (event as InputEventKey).pressed or (event as InputEventKey).echo:
		return
	match (event as InputEventKey).keycode:
		KEY_G:
			_generate(randi() % 1000000)
		KEY_ENTER, KEY_KP_ENTER:
			_generate(structure.structure_seed)
		KEY_BRACKETLEFT:
			_generate(maxi(structure.structure_seed - 1, 0))
		KEY_BRACKETRIGHT:
			_generate(structure.structure_seed + 1)
		KEY_M:
			var st := structure.settings
			st.layout_mode = MegaSettings.LayoutMode.RING_MAZE \
					if st.layout_mode == MegaSettings.LayoutMode.GRID_DUNGEON else MegaSettings.LayoutMode.GRID_DUNGEON
			_generate(structure.structure_seed)
		KEY_T:
			_jump_along_route()
		KEY_Y:
			ship.set_view(structure.get_entry_transform(structure.layout.links[0].radius * 6.0))
		KEY_1:
			for g in structure.layout.gates:
				if not structure.objectives.is_open(g.id):
					structure.objectives.open_gate(g.id)
					break
		KEY_K:
			if not structure.report_kill(ship.global_position):
				print("[Demo] kill not counted (no shut kill-count gate objective in this cavern)")
		KEY_P:
			print(structure.layout.ascii_map())
		KEY_H:
			hud.visible = not hud.visible
			help.visible = hud.visible


func _jump_along_route() -> void:
	var path := structure.layout.main_path
	_route_index = (_route_index + 1) % path.size()
	var room := structure.layout.rooms[path[_route_index]]
	var pos := structure.to_global(room.center + Vector3(0.0, room.half.y * 0.3, 0.0))
	var look := structure.to_global(room.center)
	if _route_index + 1 < path.size():
		look = structure.to_global(structure.layout.rooms[path[_route_index + 1]].center)
	ship.set_view(Transform3D(Basis.looking_at((look - pos).normalized(), Vector3.UP), pos))
	print("[Demo] jumped to cavern %d (%d of %d on the route)" % [room.id, _route_index + 1, path.size()])


## Example of hooking your own generators into the anchors.
func _on_substructure_anchor(room_id: int, anchor: Marker3D, radius: float) -> void:
	print("[Demo] substructure anchor in cavern %d, radius %.0f m, %s" % [room_id, radius, anchor.get_meta("tether")])


# ------------------------------------------------------------------ shots ----

func _wait_ready(max_frames: int) -> void:
	for i in max_frames:
		await get_tree().process_frame
		if structure.initial_load_done and not structure.busy():
			break
	for i in 12:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_shots_dir)
	img.save_png(_shots_dir.path_join(name + ".png"))
	print("[Demo] saved shot ", name)


func _view(pos_local: Vector3, look_local: Vector3) -> void:
	var pos := structure.to_global(pos_local)
	var look := structure.to_global(look_local)
	ship.set_view(Transform3D(Basis.looking_at((look - pos).normalized(), Vector3.UP), pos))


func _take_shots() -> void:
	hud.visible = true
	var layout := structure.layout
	await _wait_ready(600)
	await _shot("01_start_cavern")
	var start := layout.rooms[layout.start_room]
	_view(start.center + start.half * Vector3(-0.8, 0.6, -0.8), start.center)
	await _wait_ready(300)
	hud.visible = false
	help.visible = false
	await _shot("02_start_corner")
	# Inside a tube, looking along it.
	var tube: MegaLinkData = null
	for l in layout.links:
		if l.a >= 0 and l.winding and l.via.is_empty():
			tube = l
			break
	if tube == null:
		tube = layout.links[0]
	var i0 := tube.path.size() / 3
	_view(tube.path[i0], tube.path[mini(i0 + 3, tube.path.size() - 1)])
	await _wait_ready(300)
	await _shot("03_tube")
	# Core.
	var core := layout.rooms[layout.core_room]
	_view(core.center + core.half * Vector3(0.85, 0.5, 0.85), core.center - core.half * Vector3(0.3, 0.3, 0.3))
	await _wait_ready(600)
	await _shot("04_core")
	# A gate.
	if not layout.gates.is_empty():
		var gl: MegaLinkData = layout.links[layout.gates[0].links[0]]
		var n := gl.path.size()
		var from_i := 1 if gl.gate_near_a else n - 2
		var to_i := mini(from_i + 3, n - 1) if gl.gate_near_a else maxi(from_i - 3, 0)
		var p0 := gl.path[0] - gl.normal_a * gl.radius * 4.0 if gl.gate_near_a else gl.path[n - 1] - gl.normal_b * gl.radius * 4.0
		_view(p0, gl.path[to_i])
		await _wait_ready(300)
		await _shot("05_gate")
	# Outside.
	ship.set_view(structure.get_entry_transform(layout.hull.size.length() * 0.18))
	var out_pos: Vector3 = ship.global_position + Vector3.UP * layout.hull.size.y * 0.5
	ship.set_view(Transform3D(Basis.looking_at((structure.to_global(layout.hull.get_center()) - out_pos).normalized(), Vector3.UP), out_pos))
	await _wait_ready(200)
	await _shot("06_exterior")
	get_tree().quit()
