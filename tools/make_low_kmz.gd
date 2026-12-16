extends SceneTree
## Web "low-res first" copies of the outcrop KMZs (Felix 12-16): same model, textures
## shrunk to at most 256 px. Run by sync_from_godot.sh:
##   godot --headless -s tools/make_low_kmz.gd -- <source dir> <dest dir>
const MAX_PX := 256

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- <source dir> <dest dir>")
		quit(1)
		return
	var src: String = args[0]
	var dst: String = args[1]
	DirAccess.make_dir_recursive_absolute(dst)
	var n := 0
	for f in DirAccess.get_files_at(src):
		if f.get_extension().to_lower() != "kmz":
			continue
		var out := dst.path_join(f)
		if FileAccess.file_exists(out) and FileAccess.get_modified_time(out) >= FileAccess.get_modified_time(src.path_join(f)):
			continue   # up to date
		var z := ZIPReader.new()
		if z.open(src.path_join(f)) != OK:
			printerr("cannot read ", f)
			continue
		var p := ZIPPacker.new()
		p.open(out)
		for name in z.get_files():
			var data := z.read_file(name)
			var ext := name.get_extension().to_lower()
			if ext in ["jpg", "jpeg", "png"]:
				var img := Image.new()
				var ok := img.load_jpg_from_buffer(data) if ext != "png" else img.load_png_from_buffer(data)
				if ok == OK:
					var s := float(MAX_PX) / maxf(img.get_width(), img.get_height())
					if s < 1.0:
						img.resize(maxi(1, roundi(img.get_width() * s)), maxi(1, roundi(img.get_height() * s)), Image.INTERPOLATE_LANCZOS)
					data = img.save_jpg_to_buffer(0.8) if ext != "png" else img.save_png_to_buffer()
			p.start_file(name)
			p.write_file(data)
			p.close_file()
		p.close()
		z.close()
		n += 1
	print("low-res KMZs written: ", n)
	quit(0)
