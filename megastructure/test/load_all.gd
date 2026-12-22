extends SceneTree
## Loads every script in the module so parse errors show up. Run with:
##   godot --headless --script res://megastructure/test/load_all.gd
func _init() -> void:
	var intFailedCount := 0
	for strFolderPath in ["res://megastructure", "res://megastructure/demo", "res://megastructure/test"]:
		var objFolder := DirAccess.open(strFolderPath)
		if objFolder == null:
			continue
		for strFileName in objFolder.get_files():
			if not strFileName.ends_with(".gd") or strFileName == "load_all.gd":
				continue
			var resScript: GDScript = load(strFolderPath + "/" + strFileName)
			if resScript == null or not resScript.can_instantiate():
				print("FAILED ", strFolderPath, "/", strFileName)
				intFailedCount += 1
	print("load_all: %d failed" % intFailedCount)
	quit(1 if intFailedCount > 0 else 0)
