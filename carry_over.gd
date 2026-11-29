extends RefCounted
## Status pemain yang dibawa antar scene lewat SceneLink (parkour -> BossArena). Static var bertahan walau scene diganti.
##
## - Inventory (autoload) TIDAK perlu disimpan di sini: isinya tetap ada, asal ammo_bridge.gd tidak membersihkannya.
##   carry() memasang Engine meta "keep_inventory" yang dibaca ammo_bridge.gd.
## - Yang disimpan di sini: HP, senjata yang dipegang, dan isi magazine tiap senjata.
## - Dipulihkan HANYA setelah pindah scene lewat SceneLink (pending). Mati lalu reload tetap mulai dari awal seperti biasa.
## - Kembali ke menu utama -> clear() (run baru mulai dari nol).

static var data := {}
static var pending := false


static func clear() -> void:
	data = {}
	pending = false
	if Engine.has_meta("keep_inventory"):
		Engine.remove_meta("keep_inventory")


# Dipanggil SceneLink tepat sebelum change_scene.
static func carry(p: Node) -> void:
	if p != null and is_instance_valid(p):
		save(p)
	pending = true
	Engine.set_meta("keep_inventory", true)


static func save(p: Node) -> void:
	var d := {}
	var h := p.get_node_or_null("Health")
	if h != null:
		d["hp"] = h.current_health
	var wm = p.get("weapon_mgr")
	if wm != null:
		var mags: Dictionary = wm._mags.duplicate()
		mags[wm.current] = p.current_ammo                  # senjata yang dipegang: isi magazine ada di player
		d["weapon"] = wm.current
		d["mags"] = mags
	else:
		d["ammo"] = p.current_ammo
	data = d


static func restore(p: Node) -> void:
	if not pending or data.is_empty() or not is_instance_valid(p):
		return
	pending = false
	var h := p.get_node_or_null("Health")
	if h != null and data.has("hp"):
		h.current_health = clampf(float(data["hp"]), 1.0, h.max_health)
		h.health_changed.emit(h.current_health, h.max_health)      # HUD & efek HP rendah ikut update
	var wm = p.get("weapon_mgr")
	if wm != null and data.has("mags"):
		wm._mags = data["mags"]
		wm._refresh_owned()                                   # senjata yang dimiliki mengikuti Inventory
		var w: StringName = data["weapon"]
		wm._apply(w if wm._owned.has(w) else &"revolver")      # pasang senjata + isi magazine-nya + UI
	elif data.has("ammo"):
		p.current_ammo = int(data["ammo"])
		p._update_ammo_ui()
