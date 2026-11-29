extends Node
## Penyambung antar-scene dengan fade hitam. Satu script, dua cara pemicu:
##  - area_path diisi : pindah saat pemain masuk Area3D itu (contoh: Finish di parkour_room)
##  - boss_path diisi : pindah saat boss mati (signal "died"), lalu tunggu `delay` detik (contoh: BossArena)
## Layar hitam dipasang di root, jadi tetap menutup saat scene berganti lalu memudar di scene baru.

const CarryOver := preload("res://carry_over.gd")

@export_file("*.tscn") var next_scene := ""
@export var area_path: NodePath
@export var boss_path: NodePath
@export var player_group := "player"
@export var delay := 0.0               # jeda sebelum mulai fade (boss: biar animasi mati selesai)
@export var fade_out := 0.8
@export var fade_in := 0.8

var _going := false


func _ready() -> void:
	var area := get_node_or_null(area_path) as Area3D
	if area != null:
		area.body_entered.connect(_on_body)
	var boss := get_node_or_null(boss_path)
	if boss != null and boss.has_signal("died"):
		boss.connect("died", go)
	if area == null and boss == null:
		push_warning("SceneLink: area_path / boss_path tidak ketemu, tidak ada pemicu")


func _on_body(body: Node) -> void:
	if body.is_in_group(player_group):
		go()


func go() -> void:
	if _going:
		return
	if next_scene == "" or not ResourceLoader.exists(next_scene):
		push_warning("SceneLink: scene tujuan tidak ketemu: '%s'" % next_scene)
		return
	_going = true
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	var layer := CanvasLayer.new()
	layer.layer = 128
	var rect := ColorRect.new()
	rect.color = Color(0.0, 0.0, 0.0, 0.0)
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(rect)
	get_tree().root.add_child(layer)
	var tw := rect.create_tween()                       # tween ikut rect, tetap jalan setelah scene diganti
	tw.tween_property(rect, "color:a", 1.0, fade_out)
	tw.tween_callback(_change)
	tw.tween_interval(0.25)
	tw.tween_property(rect, "color:a", 0.0, fade_in)
	tw.tween_callback(layer.queue_free)


# Simpan status pemain + minta ammo_bridge.gd tidak mengosongkan Inventory, lalu pindah scene.
func _change() -> void:
	CarryOver.carry(get_tree().get_first_node_in_group(player_group))
	get_tree().change_scene_to_file(next_scene)
