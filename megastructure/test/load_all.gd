extends SceneTree
## Loads every script in the module so parse errors show up. Run with:
##   godot --headless --script res://megastructure/test/load_all.gd
func _init() -> void:
	var bad := 0
	for dir_path in ["res://megastructure", "res://megastructure/demo", "res://megastructure/test"]:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for f in dir.get_files():
			if not f.ends_with(".gd") or f == "load_all.gd":
				continue
			var s: GDScript = load(dir_path + "/" + f)
			if s == null or not s.can_instantiate():
				print("FAILED ", dir_path, "/", f)
				bad += 1
	print("load_all: %d failed" % bad)
	quit(1 if bad > 0 else 0)
