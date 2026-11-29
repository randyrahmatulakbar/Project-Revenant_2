extends CharacterBody3D
## Boss mecha (BossArena). Menoleh ke player, animasi "Motion" loop, HP, mati, 3 serangan + parry.
##
## Serangan: banting lantai (dekat, BISA di-parry), bola energi (jauh, BISA di-parry & dipantulkan),
## lompat (sangat jauh, tidak bisa di-parry: harus dihindari).
## Parry: pakai sistem parry.gd (group "parryable" + fungsi parried(by) + parry_point()).
##
## Node model dan collision tidak harus bernama "Model" / "Body": kalau path di bawah tidak ketemu,
## script mencari sendiri (model = anak Node3D pertama yang bukan CollisionShape3D, body = CollisionShape3D pertama).

signal damaged(hp: float, max_hp: float)
signal died

const MechaAnims = preload("res://mecha_anims.gd")
const BossMusic := preload("res://boss_music.gd")

@export_group("Status")
@export var max_health := 1500.0

@export_group("Perilaku")
@export var start_active := true       # false = diam sampai activate() dipanggil
@export var turn_speed := 2.5          # kecepatan menoleh ke player (besar = cepat)
@export var move_speed := 3.5          # 0 = tetap di dais, >0 = mendekat ke player
@export var keep_distance := 9.0       # berhenti mendekat di jarak ini
@export var gravity := 24.0

@export_group("Model")
@export var model_path := NodePath("Model")    # node model (hasil instance .glb)
@export var body_path := NodePath("Body")      # CollisionShape3D
@export var model_yaw_offset_deg := 180.0      # kalau boss menghadap terbalik, ubah ke 0
@export var anim_name := "Motion"
@export var anim_speed := 1.0

@export_group("Serangan (contoh)")
@export var slam_range := 11.0         # player lebih dekat dari ini -> boss membanting lantai (gelombang kejut)
@export var slam_radius := 10.0        # jangkauan gelombang kejut (lingkaran merah di lantai)
@export var slam_windup := 1.0         # aba-aba sebelum kena: pemain sempat lari keluar lingkaran
@export var slam_damage := 25.0
@export var slam_knockback := 7.0
@export var slam_cooldown := 3.0
@export var ranged_max := 40.0         # player lebih jauh dari slam_range tapi masih di bawah ini -> tembak bola energi
@export var ranged_damage := 10.0
@export var bolt_count := 3
@export var bolt_speed := 20.0
@export var ranged_cooldown := 4.0
@export var jump_min_dist := 18.0      # player lebih jauh dari ini -> boss melompat ke arah player
@export var jump_air_time := 1.1       # lama di udara (detik); makin kecil = lompatan makin cepat & rendah
@export var jump_max_dist := 32.0      # jarak lompat maksimal
@export var jump_windup := 0.6         # menunduk dulu sebelum lompat
@export var land_radius := 6.0         # jangkauan hantaman saat mendarat
@export var land_damage := 30.0
@export var land_knockback := 9.0
@export var jump_cooldown := 7.0

@export_group("Peluru (rudal)")
@export_file("*.glb") var missile_path := "res://models/hellfire_missile.glb"   # model rudal; kosong / tidak ketemu = bola energi lama
@export var missile_length := 2.2      # panjang rudal di game (meter)
@export var missile_flip := false      # kalau rudal terbang mundur (ekor di depan), centang ini
@export var muzzle_forward := 1.0      # titik keluar peluru digeser sekian meter dari tangan ke arah sasaran

@export_group("Parry")
@export var slam_parry_open := 0.4     # jendela parry banting lantai: separuh akhir aba-aba (ada kilat kuning sebagai tanda)
@export var stun_time := 2.5           # boss terhuyung selama ini setelah di-parry (tidak bergerak, tidak menyerang)
@export var parry_damage := 120.0      # damage ke boss saat banting lantainya di-parry
@export var reflect_damage := 90.0     # damage bola energi yang dipantulkan balik ke boss
@export var reflect_speed_mult := 1.6
@export var parry_point_height := 2.5  # titik "badan" boss yang dihitung parry.gd (tinggi dari kaki)
@export var parry_point_reach := 3.0   # titik itu digeser sekian meter ke arah player. Makin besar = parry makin mudah dari jauh

@export_group("Health bar & efek")
@export var show_bar := true
@export var boss_name := "SECURITY MECHA"
@export var font: Font                  # font game (sama seperti di menu); kosong = font bawaan
@export var bar_segments := 4          # jumlah sekat bar (HP pemain = 4)
@export var shake_fx := true            # kamera bergetar saat banting lantai / mendarat / mati

@export_group("Musik")
@export var music_enabled := true                               # lagu boss fight + efek UI mengikuti bagian lagu
@export_file("*.mp3", "*.ogg", "*.wav") var music_path := "res://sfx/you_cant_run_from_me.mp3"
@export var music_volume_db := -3.0
@export var music_fx := true                                    # false = lagu saja, tanpa efek UI

@export_group("Mati")
@export var free_after_death := 3.0    # detik sebelum boss dihapus dari scene

var health := 0.0
var active := false
var dead := false

var _player: Node3D
var _anim: AnimationPlayer
var _base_clip := ""                  # nama animasi dasar ("Motion")
var _skel: Skeleton3D
var _hands: Array[int] = []            # index tulang tangan kiri & kanan (titik keluar peluru)
var _missile: PackedScene
var _model: Node3D
var _body: CollisionShape3D
var _model_y := 0.0
var _attacking := false
var _atk_id := 0                       # naik tiap serangan dibatalkan (parry); coroutine lama berhenti sendiri
var _atk_tw: Tween
var _ring: MeshInstance3D
var _parry_open := false
var _stun_t := 0.0
var _leaping := false
var _leap_t := 0.0
var _leap_T := 1.0
var _leap_from := Vector3.ZERO
var _leap_vh := Vector3.ZERO
var _leap_vy := 0.0
var _bar: BossBar
var _music                             # BossMusic (boss_music.gd), tanpa tipe supaya anggotanya bebas diakses
var _flash_mat: StandardMaterial3D
var _flash_tw: Tween
var _shake_tw: Tween
var _cd := 1.5                         # jeda sebelum serangan pertama
var _jump_cd := 3.0


func _ready() -> void:
	_model = get_node_or_null(model_path) as Node3D
	if _model == null:
		for c in get_children():
			if c is Node3D and not (c is CollisionShape3D) and not (c is CollisionPolygon3D):
				_model = c
				break
	_body = get_node_or_null(body_path) as CollisionShape3D
	if _body == null:
		for c in get_children():
			if c is CollisionShape3D:
				_body = c
				break
	if _model == null:
		push_warning("BossMecha: node model tidak ketemu. Isi `model_path` di Inspector dengan node hasil instance .glb.")
	if _body == null:
		push_warning("BossMecha: CollisionShape3D tidak ketemu.")

	health = max_health
	if _model != null:
		_model_y = _model.position.y
		_model.rotation.y = deg_to_rad(model_yaw_offset_deg)
		_setup_animation()
	active = start_active
	_setup_flash()
	_load_missile()
	_build_bar()
	if active:
		_bar_appear()
		_start_music()


func _setup_animation() -> void:
	var found := _model.find_children("*", "AnimationPlayer", true, false)
	if found.is_empty():
		push_warning("BossMecha: AnimationPlayer tidak ketemu di model")
		return
	_anim = found[0] as AnimationPlayer
	var clip := anim_name
	if not _anim.has_animation(clip):
		clip = ""
		for n in _anim.get_animation_list():
			if n != &"RESET":
				clip = String(n)
				break
	if clip == "":
		push_warning("BossMecha: tidak ada animasi untuk diputar")
		return
	_base_clip = clip
	_anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	_anim.speed_scale = anim_speed
	_anim.play(clip)
	_build_attack_anims()


func _build_attack_anims() -> void:
	var sk := _model.find_children("*", "Skeleton3D", true, false)
	if sk.is_empty():
		push_warning("BossMecha: Skeleton3D tidak ketemu, animasi serangan dilewati")
		return
	_skel = sk[0] as Skeleton3D
	for pre in ["hand_l_", "hand_r_"]:
		for i in _skel.get_bone_count():
			var nm := _skel.get_bone_name(i)
			if nm.begins_with(pre) and not nm.ends_with("scaleCompensation"):
				_hands.append(i)
				break
	var lib: AnimationLibrary = MechaAnims.new().build(self, sk[0] as Skeleton3D, _anim.get_node(_anim.root_node))
	if lib == null:
		return
	_anim.add_animation_library("boss", lib)
	for n in lib.get_animation_list():
		_anim.set_blend_time("boss/" + n, _base_clip, 0.3)


func _load_missile() -> void:
	if missile_path != "" and ResourceLoader.exists(missile_path):
		_missile = load(missile_path) as PackedScene
	if _missile == null:
		push_warning("BossMecha: model rudal tidak ketemu di '%s', pakai bola energi biasa" % missile_path)


# Titik keluar peluru = tangan yang sedang menodong (tangan kanan boss). Cadangan: titik lama di atas badan.
func _muzzle() -> Vector3:
	if _skel == null or _hands.is_empty():
		return global_position + Vector3(0.0, 4.5, 0.0)
	var best := Vector3.ZERO
	var best_x := -INF
	for i in _hands:
		var p := _skel.global_transform * _skel.get_bone_global_pose(i).origin
		var x := to_local(p).x
		if x > best_x:
			best_x = x
			best = p
	return best


# duration > 0: clip diputar supaya selesai tepat dalam sekian detik
func _play_clip(clip: String, duration := 0.0, blend := 0.15) -> void:
	var full := "boss/" + clip
	if _anim == null or not _anim.has_animation(full) or (dead and clip != "death"):
		return
	var spd := 1.0
	if duration > 0.0:
		spd = _anim.get_animation(full).length / duration
	_anim.play(full, blend, spd)


func _play_base(blend := 0.3) -> void:
	if _anim != null and _base_clip != "" and not dead:
		_anim.play(_base_clip, blend)


func _queue_base() -> void:
	if _anim != null and _base_clip != "" and not dead:
		_anim.queue(_base_clip)


func activate() -> void:
	active = true
	_bar_appear()
	_start_music()


func take_damage(amount: float, _hit_pos: Vector3 = Vector3.ZERO) -> void:
	if dead:
		return
	health = maxf(health - amount, 0.0)
	damaged.emit(health, max_health)
	if _bar != null:
		_bar.set_health(health)
	_flash(Color(1, 1, 1), 0.5, 0.1)
	_hit_sparks()
	if health <= 0.0:
		_die()


func _physics_process(delta: float) -> void:
	if dead:
		return
	if _leaping:                                  # lompatan dihitung langsung (tanpa collision): pasti mendarat di titik tujuan
		_leap_t += delta
		var t := minf(_leap_t, _leap_T)
		global_position = Vector3(
			_leap_from.x + _leap_vh.x * t,
			_leap_from.y + _leap_vy * t - 0.5 * gravity * t * t,
			_leap_from.z + _leap_vh.z * t)
		if _leap_t >= _leap_T:
			_land()
		return
	if _stun_t > 0.0:                             # terhuyung setelah di-parry
		_stun_t -= delta
		velocity.x = 0.0
		velocity.z = 0.0
		if not is_on_floor():
			velocity.y -= gravity * delta
		else:
			velocity.y = 0.0
		move_and_slide()
		if _stun_t <= 0.0:
			if _anim != null:
				_anim.speed_scale = anim_speed
				_play_base(0.3)
			if _bar != null:
				_bar.stagger = false
		return

	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		velocity.y = 0.0
	velocity.x = 0.0
	velocity.z = 0.0

	if active:
		if _player == null or not is_instance_valid(_player):
			_player = get_tree().get_first_node_in_group("player") as Node3D
		if _player:
			var to := _player.global_position - global_position
			to.y = 0.0
			var dist := to.length()
			if dist > 0.1:
				var target := atan2(-to.x, -to.z)
				rotation.y = lerp_angle(rotation.y, target, 1.0 - exp(-turn_speed * (0.25 if _attacking else 1.0) * delta))
				if move_speed > 0.0 and dist > keep_distance and not _attacking:
					var dir := to / dist
					velocity.x = dir.x * move_speed
					velocity.z = dir.z * move_speed
			_cd -= delta
			_jump_cd -= delta
			if not _attacking and _cd <= 0.0:
				if dist <= slam_range:
					_slam()
				elif dist >= jump_min_dist and _jump_cd <= 0.0:
					_jump()
				elif dist <= ranged_max:
					_ranged()
	move_and_slide()


func _die() -> void:
	dead = true
	active = false
	_atk_id += 1
	_close_parry()
	velocity = Vector3.ZERO
	if _bar != null:
		_bar.die()
	_death_fx()
	if _music != null and is_instance_valid(_music):
		_music.boss_down()
	if _body != null:
		_body.set_deferred("disabled", true)
	if _anim != null and _anim.has_animation("boss/death"):
		_play_clip("death", 0.0, 0.1)
	elif _anim != null:
		_anim.pause()
	died.emit()
	var tw := create_tween()
	if _model != null:
		tw.tween_property(_model, "position:y", -3.0, free_after_death) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	else:
		tw.tween_interval(free_after_death)
	tw.tween_callback(queue_free)


# ---------- MUSIK ----------
# Node musik dipasang di scene (sebagai saudara boss) supaya tidak ikut hilang saat boss dihapus dan bisa memudar sendiri.
func _start_music() -> void:
	if not music_enabled or _music != null or dead:
		return
	_music = BossMusic.new()
	_music.stream_path = music_path
	_music.volume_db = music_volume_db
	_music.use_fx = music_fx
	_music.beat.connect(_on_music_beat)
	get_parent().add_child.call_deferred(_music)


func _on_music_beat(_n: int, in_bar: int) -> void:
	if _bar != null:
		_bar.beat = 1.0 if in_bar == 0 else 0.55


func _music_call(method: StringName) -> void:
	if _music != null and is_instance_valid(_music):
		_music.call(method)


func _music_impact(power: float) -> void:
	if _music != null and is_instance_valid(_music):
		_music.impact(power)


# ---------- SERANGAN ----------
# 1) Dekat: banting lantai. Lingkaran merah membesar selama slam_windup, boss terangkat sedikit.
#    Separuh akhir aba-aba = jendela PARRY (kilat kuning). Parry berhasil -> serangan batal, boss terhuyung + kena damage.
#    Tanpa parry: kalau pemain masih di dalam lingkaran dia kena slam_damage.
func _slam() -> void:
	_attacking = true
	_atk_id += 1
	var my := _atk_id
	_ring = _make_ring()
	_atk_tw = create_tween().set_parallel(true)
	_atk_tw.tween_property(_ring, "scale", Vector3.ONE, slam_windup)
	_play_clip("slam_windup", slam_windup, 0.2)
	var open := clampf(slam_parry_open, 0.05, slam_windup)
	await get_tree().create_timer(slam_windup - open).timeout
	if my != _atk_id or dead:
		return
	_parry_open = true
	add_to_group("parryable")
	if _bar != null:
		_bar.parry_cue = true
	_cue()
	var lead := minf(0.12, open)                         # ayunan turun mulai sedikit sebelum hantaman
	await get_tree().create_timer(open - lead).timeout
	if my != _atk_id or dead:
		return
	_play_clip("slam_strike", 0.0, 0.04)
	await get_tree().create_timer(lead).timeout
	if my != _atk_id or dead:
		return
	_close_parry()
	if _player != null and is_instance_valid(_player):
		var to := _player.global_position - global_position
		to.y = 0.0
		if to.length() <= slam_radius:
			_hurt_player(slam_damage, slam_knockback)
	var ring := _ring
	_ring = null
	_fade_ring(ring, 0.35)
	_slam_impact()
	_play_clip("slam_recover", 0.0, 0.05)
	_queue_base()
	_cd = slam_cooldown
	_attacking = false


# 2) Jauh: tembak beberapa bola energi. Tiap bola bisa di-parry -> dipantulkan balik ke boss.
func _ranged() -> void:
	_attacking = true
	_play_clip("aim", 0.5, 0.2)
	await get_tree().create_timer(0.5).timeout
	for i in bolt_count:
		if dead or _player == null or not is_instance_valid(_player):
			break
		var hand := _muzzle()
		var target := _player.global_position + Vector3(0.0, 1.0, 0.0)
		var origin := hand + (target - hand).normalized() * muzzle_forward
		var b := Bolt.new()
		b.damage = ranged_damage
		b.shooter = self
		b.speed = bolt_speed
		b.reflect_damage = reflect_damage
		b.reflect_mult = reflect_speed_mult
		b.model_scene = _missile
		b.model_length = missile_length
		b.model_flip = missile_flip
		b.dir = (target - origin).normalized()
		get_tree().current_scene.add_child(b)
		b.global_position = origin
		_play_clip("recoil", 0.0, 0.02)
		await get_tree().create_timer(0.3).timeout
	_play_base(0.4)
	_cd = ranged_cooldown
	_attacking = false


# 3) Sangat jauh: menunduk sebentar, lalu melompat ke posisi pemain. Mendarat = hantaman area (land_radius).
#    Tidak bisa di-parry; hindari dengan lari keluar lingkaran.
func _jump() -> void:
	_attacking = true
	_play_clip("jump_crouch", jump_windup, 0.2)
	await get_tree().create_timer(jump_windup).timeout
	if dead or _player == null or not is_instance_valid(_player):
		_attacking = false
		return
	var to := _player.global_position - global_position
	to.y = 0.0
	if to.length() > jump_max_dist:
		to = to.normalized() * jump_max_dist
	rotation.y = atan2(-to.x, -to.z)
	var t := maxf(jump_air_time, 0.3)
	_leap_from = global_position
	_leap_T = t
	_leap_vh = Vector3(to.x / t, 0.0, to.z / t)
	_leap_vy = 0.5 * gravity * t                                 # naik lalu turun, mendarat di ketinggian awal tepat setelah t detik
	_leap_t = 0.0
	if _body != null:
		_body.set_deferred("disabled", true)                     # bebas collision selama di udara: menembus pilar / pemain
	_leaping = true
	_play_clip("jump_air", t, 0.1)


func _land() -> void:
	_leaping = false
	velocity = Vector3.ZERO
	global_position.y = _leap_from.y
	if _body != null:
		_body.set_deferred("disabled", false)
	var ring := _make_ring(land_radius)
	ring.scale = Vector3.ONE
	if _player != null and is_instance_valid(_player):
		var to := _player.global_position - global_position
		to.y = 0.0
		if to.length() <= land_radius:
			_hurt_player(land_damage, land_knockback)
	_fade_ring(ring, 0.5)
	_ring_fx(global_position + Vector3(0, 0.1, 0), Color(0.87, 0.65, 0.54, 0.9), land_radius * 1.3, 0.45)
	_light(global_position + Vector3(0, 1.0, 0), Color(1.0, 0.4, 0.2), 4.0, 0.3, 12.0)
	_shake(0.4, 0.5)
	_music_impact(0.8)
	_play_clip("jump_land", 0.0, 0.04)
	_queue_base()
	_burst(global_position + Vector3(0, 0.3, 0), Color(0.55, 0.5, 0.45), 26, 0.2, 5.0, 0.8)
	_jump_cd = jump_cooldown
	_cd = 1.5
	_attacking = false


# ---------- PARRY ----------
# Dipanggil parry.gd (boss ada di group "parryable" hanya saat jendela parry banting lantai terbuka).
func parried(_by: Node = null) -> void:
	if dead or not _parry_open:
		return
	_close_parry()
	_atk_id += 1                                         # batalkan banting lantai yang sedang berjalan
	if _atk_tw != null:
		_atk_tw.kill()
	if _ring != null and is_instance_valid(_ring):
		_ring.queue_free()
	_ring = null
	if _model != null:
		create_tween().tween_property(_model, "position:y", _model_y, 0.15)
	_stun_t = stun_time
	_attacking = false
	_cd = 1.0
	if _anim != null and _anim.has_animation("boss/stagger"):
		_play_clip("stagger", 0.0, 0.08)               # terhuyung (loop) selama stun
	elif _anim != null:
		_anim.speed_scale = 0.0                          # fallback: beku
	if _bar != null:
		_bar.parry_cue = false
		_bar.stagger = true
	_flash(Color(1.0, 0.9, 0.4), 0.8, 0.3)
	_music_call(&"parry_hit")
	_shake(0.2, 0.25)
	var c := parry_point()
	_burst(c, Color(1.0, 0.85, 0.3), 28, 0.14, 9.0, 0.5, Vector3.UP, 180.0)
	_ring_fx(global_position + Vector3(0, 0.1, 0), Color(1.0, 0.9, 0.5, 0.95), 7.0, 0.4)
	_light(c, Color(1.0, 0.8, 0.4), 5.0, 0.3, 10.0)
	take_damage(parry_damage)


# Titik yang dipakai parry.gd untuk jarak & sudut: badan boss, digeser ke arah pemain (boss besar, kakinya jauh dari kamera)
func parry_point() -> Vector3:
	var p := global_position + Vector3(0.0, parry_point_height, 0.0)
	if _player != null and is_instance_valid(_player):
		var to := _player.global_position - global_position
		to.y = 0.0
		if to.length() > 0.01:
			p += to.normalized() * minf(parry_point_reach, to.length())
	return p


func _close_parry() -> void:
	_parry_open = false
	if _bar != null:
		_bar.parry_cue = false
	if is_in_group("parryable"):
		remove_from_group("parryable")


# Tanda "sekarang bisa di-parry": percik + kilat kuning di badan boss
func _cue() -> void:
	var c := parry_point()
	_burst(c, Color(1.0, 0.9, 0.35), 14, 0.12, 5.0, 0.35, Vector3.UP, 70.0)
	_light(c, Color(1.0, 0.85, 0.3), 4.0, 0.25, 9.0)


# ---------- DAMAGE KE PEMAIN ----------
# Sama seperti enemy_base.hurt_player: HP pemain ada di child node "Health" (health.gd).
func _hurt_player(amount: float, knockback: float = 0.0) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	_player.set_meta("last_hit_by", "BOSS MECHA")             # dibaca layar kematian (player-test.gd _on_died)
	_player.set_meta("last_hit_time", Time.get_ticks_msec())
	var h := _player.get_node_or_null("Health")
	if h != null and h.has_method("take_damage"):
		h.take_damage(amount)
	else:
		push_warning("BossMecha: node Health pada pemain tidak ketemu")
	if knockback > 0.0 and "velocity" in _player:
		var d := _player.global_position - global_position
		d.y = 0.0
		_player.velocity += d.normalized() * knockback + Vector3(0.0, 1.2, 0.0)
	_burst(_player.global_position, Color(0.85, 0.08, 0.06), 12, 0.06, 4.5, 0.45)
	_music_call(&"hurt")


# ---------- EFEK ----------
# Hantaman banting lantai: dua gelombang kejut (salmon + merah), debu, kilatan, kamera bergetar
func _slam_impact() -> void:
	var base := global_position + Vector3(0, 0.1, 0)
	_ring_fx(base, Color(0.87, 0.65, 0.54, 0.9), slam_radius, 0.5)
	_ring_fx(base, Color(0.78, 0.2, 0.17, 0.9), slam_radius * 0.7, 0.38)
	_burst(global_position + Vector3(0, 0.3, 0), Color(0.55, 0.5, 0.45), 40, 0.25, 9.0, 0.9, Vector3.UP, 85.0)
	_burst(global_position + Vector3(0, 0.3, 0), Color(1.0, 0.45, 0.12), 18, 0.08, 8.0, 0.6, Vector3.UP, 70.0)
	_light(global_position + Vector3(0, 1.0, 0), Color(1.0, 0.4, 0.2), 5.0, 0.35, 14.0)
	_shake(0.35, 0.45)
	_music_impact(1.0)


func _hit_sparks() -> void:
	var p := global_position + Vector3(randf_range(-1.0, 1.0), randf_range(1.2, 4.5), randf_range(-1.0, 1.0))
	if _player != null and is_instance_valid(_player):
		var to := _player.global_position - global_position
		to.y = 0.0
		p += to.normalized() * 1.2
	_burst(p, Color(1.0, 0.75, 0.35), 6, 0.08, 5.0, 0.3, Vector3.UP, 120.0)


# Mati: ledakan beruntun di sekujur badan, ledakan besar di akhir
func _death_fx() -> void:
	_flash(Color(1.0, 0.3, 0.1), 0.8, 0.5)
	_shake(0.5, 0.8)
	var n := 10
	var gap := maxf(free_after_death - 0.4, 0.5) / float(n)
	var tw := create_tween()
	for i in n:
		tw.tween_callback(_explode_random)
		tw.tween_interval(gap)
	tw.tween_callback(_final_blast)


func _explode_random() -> void:
	var p := global_position + Vector3(randf_range(-1.4, 1.4), randf_range(0.8, 5.0), randf_range(-1.4, 1.4))
	_burst(p, Color(1.0, 0.55, 0.15), 14, 0.14, 6.0, 0.5, Vector3.UP, 180.0)
	_burst(p, Color(0.2, 0.2, 0.2), 6, 0.2, 3.0, 0.8, Vector3.UP, 180.0)
	_light(p, Color(1.0, 0.5, 0.2), 4.0, 0.25, 8.0)
	_flash(Color(1.0, 0.45, 0.15), 0.5, 0.15)
	_shake(0.12, 0.15)


func _final_blast() -> void:
	var c := global_position + Vector3(0, 2.5, 0)
	_burst(c, Color(1.0, 0.6, 0.2), 60, 0.25, 12.0, 1.0, Vector3.UP, 180.0)
	_burst(c, Color(1.0, 0.95, 0.8), 24, 0.1, 16.0, 0.5, Vector3.UP, 180.0)
	_ring_fx(global_position + Vector3(0, 0.1, 0), Color(0.87, 0.65, 0.54, 0.95), 9.0, 0.6)
	_ring_fx(global_position + Vector3(0, 0.1, 0), Color(0.78, 0.2, 0.17, 0.95), 6.0, 0.45)
	_light(c, Color(1.0, 0.6, 0.3), 9.0, 0.6, 20.0)
	_shake(0.8, 0.7)


# ---------- HEALTH BAR & KILAT MODEL ----------
func _build_bar() -> void:
	if not show_bar:
		return
	var layer := CanvasLayer.new()
	layer.layer = 15
	add_child(layer)
	_bar = BossBar.new()
	var bf := font
	if bf == null and ResourceLoader.exists("res://font/Rajdhani-Bold.ttf"):
		bf = load("res://font/Rajdhani-Bold.ttf")            # font HUD game (sama dengan StatusHUD)
	_bar.font = bf
	_bar.title = boss_name
	_bar.segments = bar_segments
	_bar.max_hp = max_health
	layer.add_child(_bar)


func _bar_appear() -> void:
	if _bar != null:
		_bar.appear()


func _setup_flash() -> void:
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.albedo_color = Color(1, 1, 1, 0)
	if _model != null:
		for n in _model.find_children("*", "MeshInstance3D", true, false):
			(n as MeshInstance3D).material_overlay = _flash_mat


func _flash(color: Color, strength: float, time: float) -> void:
	if _flash_mat == null:
		return
	if _flash_tw != null:
		_flash_tw.kill()
	_flash_mat.albedo_color = Color(color.r, color.g, color.b, strength)
	_flash_tw = create_tween()
	_flash_tw.tween_property(_flash_mat, "albedo_color:a", 0.0, time)


# Kamera pemain bergetar (pakai h_offset / v_offset supaya tidak bentrok dengan bobbing & parry)
func _shake(power: float, time: float) -> void:
	if not shake_fx or _player == null or not is_instance_valid(_player):
		return
	var cam := _player.get("camera") as Camera3D
	if cam == null:
		return
	if _shake_tw != null:
		_shake_tw.kill()
	_shake_tw = create_tween()
	var steps := maxi(int(time / 0.04), 2)
	for i in steps:
		var k := 1.0 - float(i) / float(steps)
		_shake_tw.tween_property(cam, "h_offset", randf_range(-1.0, 1.0) * power * k, 0.04)
		_shake_tw.parallel().tween_property(cam, "v_offset", randf_range(-1.0, 1.0) * power * k, 0.04)
	_shake_tw.tween_property(cam, "h_offset", 0.0, 0.05)
	_shake_tw.parallel().tween_property(cam, "v_offset", 0.0, 0.05)


func _make_ring(radius := -1.0) -> MeshInstance3D:
	if radius < 0.0:
		radius = slam_radius
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = 0.04
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.1, 0.05, 0.35)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(0.0, 0.08, 0.0)
	mi.scale = Vector3(0.05, 1.0, 0.05)
	var edge := MeshInstance3D.new()                    # garis tepi menyala
	var et := TorusMesh.new()
	et.outer_radius = radius
	et.inner_radius = maxf(radius - 0.35, 0.1)
	et.rings = 64
	et.ring_segments = 6
	var em := StandardMaterial3D.new()
	em.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	em.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	em.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	em.cull_mode = BaseMaterial3D.CULL_DISABLED
	em.albedo_color = Color(0.95, 0.4, 0.3, 0.9)
	et.material = em
	edge.mesh = et
	edge.scale = Vector3(1.0, 0.3, 1.0)
	edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_child(edge)
	mi.set_meta("edge_mat", em)
	add_child(mi)
	return mi


func _fade_ring(ring: MeshInstance3D, time: float) -> void:
	var fade := create_tween().set_parallel(true)
	fade.tween_property(ring.material_override, "albedo_color:a", 0.0, time)
	var em = ring.get_meta("edge_mat", null)
	if em != null:
		fade.tween_property(em, "albedo_color:a", 0.0, time)
	fade.chain().tween_callback(ring.queue_free)


func _burst(pos: Vector3, color: Color, amount: int, size: float, speed: float, life: float, dir: Vector3 = Vector3.UP, spread: float = 80.0) -> void:
	var p := CPUParticles3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size, size, size)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mesh.material = mat
	p.mesh = mesh
	p.one_shot = true
	p.explosiveness = 1.0
	p.amount = amount
	p.lifetime = life
	p.direction = dir
	p.spread = spread
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, -9.8, 0)
	get_tree().current_scene.add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(life + 0.3).timeout.connect(p.queue_free)


func _light(pos: Vector3, color: Color, energy: float, time: float, light_range: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = color
	l.light_energy = energy
	l.omni_range = light_range
	l.shadow_enabled = false
	get_tree().current_scene.add_child(l)
	l.global_position = pos
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, time).set_ease(Tween.EASE_OUT)
	tw.tween_callback(l.queue_free)


func _ring_fx(pos: Vector3, color: Color, radius: float, time: float) -> void:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.9
	tm.outer_radius = 1.0
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = color
	tm.material = mat
	mi.mesh = tm
	mi.scale = Vector3.ONE * 0.3
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_tree().current_scene.add_child(mi)
	mi.global_position = pos
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(radius, minf(radius, 0.4), radius), time).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, time).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(mi.queue_free)


## Bola energi: lurus ke depan. Kena pemain = damage. Bisa di-parry (group "parryable"):
## dipantulkan balik ke boss dengan damage reflect_damage. Kena apa pun selain boss/pemain = hilang.
class Bolt extends Area3D:
	var dir := Vector3.FORWARD
	var speed := 20.0
	var damage := 10.0
	var life := 6.0
	var shooter: Node
	var reflected := false
	var model_scene: PackedScene            # kalau ada: dipakai menggantikan bola
	var model_length := 2.2
	var model_flip := false
	var _pivot: Node3D
	var reflect_damage := 90.0
	var reflect_mult := 1.6
	var _mat: StandardMaterial3D
	var _glow: OmniLight3D
	var _trail: CPUParticles3D

	func _ready() -> void:
		collision_layer = 0
		collision_mask = 0xFFFFFFFF
		add_to_group("parryable")
		var cs := CollisionShape3D.new()
		var sh := SphereShape3D.new()
		sh.radius = 0.4
		cs.shape = sh
		add_child(cs)
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.35
		sm.height = 0.7
		mi.mesh = sm
		_mat = StandardMaterial3D.new()
		_mat.albedo_color = Color(1.0, 0.4, 0.15)
		_mat.emission_enabled = true
		_mat.emission = Color(1.0, 0.3, 0.1)
		_mat.emission_energy_multiplier = 3.0
		mi.material_override = _mat
		if model_scene != null:
			_add_model()
			mi.free()                                   # bola tidak dipakai kalau ada model rudal
		else:
			add_child(mi)
		_glow = OmniLight3D.new()
		_glow.light_color = Color(1.0, 0.4, 0.2)
		_glow.omni_range = 4.0
		add_child(_glow)
		_trail = CPUParticles3D.new()                          # jejak api di belakang bola
		var tm := BoxMesh.new()
		tm.size = Vector3.ONE * 0.14
		var trm := StandardMaterial3D.new()
		trm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		trm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		trm.vertex_color_use_as_albedo = true
		tm.material = trm
		_trail.mesh = tm
		_trail.amount = 28
		_trail.lifetime = 0.45
		_trail.local_coords = false
		_trail.direction = Vector3.UP
		_trail.spread = 180.0
		_trail.initial_velocity_min = 0.3
		_trail.initial_velocity_max = 1.2
		_trail.gravity = Vector3.ZERO
		var ramp := Gradient.new()
		ramp.colors = PackedColorArray([Color(1.0, 0.75, 0.3, 0.95), Color(1.0, 0.2, 0.05, 0.0)])
		_trail.color_ramp = ramp
		_trail.emitting = true
		if _pivot != null:
			_trail.position = Vector3(0.0, 0.0, model_length * 0.45)     # api keluar dari ekor rudal
		add_child(_trail)
		body_entered.connect(_hit)
		_face()

	func _add_model() -> void:
		_pivot = Node3D.new()
		add_child(_pivot)
		var inst := model_scene.instantiate()
		_pivot.add_child(inst)
		_pivot.rotation_degrees.x = 90.0 if model_flip else -90.0         # moncong model (+Y) -> arah terbang (-Z)
		var big := 0.0
		for m in inst.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			var ab := mi.global_transform * mi.get_aabb()
			big = maxf(big, maxf(ab.size.x, maxf(ab.size.y, ab.size.z)))
		if big > 0.0:
			_pivot.scale = Vector3.ONE * (model_length / big)               # ukuran asli model bebas, dipaskan ke model_length

	func _face() -> void:
		if _pivot != null and dir.length_squared() > 0.0001:
			look_at(global_position + dir, Vector3.UP)

	func _tint_model() -> void:
		var ov := StandardMaterial3D.new()
		ov.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ov.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ov.albedo_color = Color(0.4, 0.85, 1.0, 0.5)
		for m in _pivot.find_children("*", "MeshInstance3D", true, false):
			(m as MeshInstance3D).material_overlay = ov

	func _impact() -> void:
		var p := CPUParticles3D.new()
		var m := BoxMesh.new()
		m.size = Vector3.ONE * 0.1
		var mt := StandardMaterial3D.new()
		mt.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mt.albedo_color = Color(0.4, 0.85, 1.0) if reflected else Color(1.0, 0.55, 0.2)
		m.material = mt
		p.mesh = m
		p.one_shot = true
		p.explosiveness = 1.0
		p.amount = 16
		p.lifetime = 0.45
		p.spread = 180.0
		p.initial_velocity_min = 2.0
		p.initial_velocity_max = 6.0
		p.gravity = Vector3(0.0, -6.0, 0.0)
		get_tree().current_scene.add_child(p)
		p.global_position = global_position
		p.emitting = true
		get_tree().create_timer(0.8).timeout.connect(p.queue_free)

	func _physics_process(d: float) -> void:
		global_position += dir * speed * d
		_face()
		life -= d
		if life <= 0.0:
			queue_free()

	func parry_point() -> Vector3:
		return global_position

	func parried(_by: Node = null) -> void:
		if reflected:
			return
		reflected = true
		remove_from_group("parryable")
		damage = reflect_damage
		speed *= reflect_mult
		life = 6.0
		if is_instance_valid(shooter) and shooter is Node3D:
			dir = ((shooter as Node3D).global_position + Vector3(0.0, 3.0, 0.0) - global_position).normalized()
		else:
			dir = -dir
		_mat.albedo_color = Color(0.4, 0.85, 1.0)             # berubah biru = sekarang milik pemain
		_mat.emission = Color(0.3, 0.8, 1.0)
		_glow.light_color = Color(0.4, 0.8, 1.0)
		_trail.color_ramp.colors = PackedColorArray([Color(0.6, 0.95, 1.0, 0.95), Color(0.2, 0.5, 1.0, 0.0)])
		if _pivot != null:
			_tint_model()                                         # rudal jadi kebiruan = milik pemain

	func _hit(body: Node) -> void:
		if reflected:
			if body.is_in_group("player"):
				return
			if body.is_in_group("boss") and body.has_method("take_damage"):
				body.take_damage(damage)
			_impact()
			queue_free()
			return
		if body.is_in_group("boss"):
			return
		if body.is_in_group("player") and is_instance_valid(shooter):
			shooter.call("_hurt_player", damage)
		_impact()
		queue_free()


## Health bar boss. Bahasa visual sama dengan panel HP / AMMO dan StatusHUD:
## panel jajargenjang miring ("/") dengan border tipis, strip salmon di kiri, huruf Rajdhani,
## label kecil redup + teks besar, bar merah dengan sekat miring tipis, ghost bar redup di belakangnya.
## Tambahan khusus boss: kilat saat kena, animasi muncul, tanda [ PARRY ] / STAGGERED.
class BossBar extends Control:
	const PANEL := Color("1c2828ee")
	const BORDER := Color("7d6354")
	const ACCENT := Color("dea68a")
	const TEXT := Color("eadccf")
	const DIM := Color(0.788, 0.604, 0.494)
	const RED := Color(0.78, 0.2, 0.17)
	const GOLD := Color(1.0, 0.85, 0.35)
	var font: Font
	var title := "BOSS"
	var segments := 4
	var max_hp := 1.0
	var frac := 1.0          # HP sebenarnya (0..1)
	var ghost := 1.0         # bar bayangan: turun pelan menyusul frac
	var reveal := 0.0        # animasi muncul (0..1)
	var boot := 0.0          # bar terisi saat muncul (0..1)
	var flash := 0.0
	var beat := 0.0          # denyut musik (1 = downbeat)
	var shake := 0.0
	var stagger := false
	var parry_cue := false
	var dead := false
	var _t := 0.0
	var _ghost_wait := 0.0
	var _shown := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func appear() -> void:
		if _shown or dead:
			return
		_shown = true
		flash = 1.0
		var tw := create_tween().set_parallel(true)
		tw.tween_property(self, "reveal", 1.0, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(self, "boot", 1.0, 0.9).set_delay(0.25).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)

	func set_health(hp: float) -> void:
		var nf := clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)
		if nf < frac - 0.0001:
			flash = 1.0
			shake = 1.0
			_ghost_wait = 0.45
		frac = nf
		if ghost < frac:
			ghost = frac

	func die() -> void:
		if dead:
			return
		dead = true
		stagger = false
		parry_cue = false
		flash = 1.0
		shake = 1.5
		frac = 0.0
		_ghost_wait = 0.2
		var tw := create_tween()
		tw.tween_interval(1.4)
		tw.tween_property(self, "reveal", 0.0, 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)

	func _process(d: float) -> void:
		_t += d
		flash = move_toward(flash, 0.0, d * 3.2)
		beat = move_toward(beat, 0.0, d * 3.0)
		shake = move_toward(shake, 0.0, d * 5.0)
		if _ghost_wait > 0.0:
			_ghost_wait -= d
		else:
			ghost = move_toward(ghost, frac, d * 0.45)
		if reveal > 0.001:
			queue_redraw()

	func _c(c: Color, a: float) -> Color:
		return Color(c.r, c.g, c.b, c.a * a)

	# jajargenjang "/": kiri-atas digeser sk ke kanan (sama seperti Entry di status_hud.gd)
	func _para(x0: float, w: float, y: float, h: float, sk: float) -> PackedVector2Array:
		return PackedVector2Array([Vector2(x0 + sk, y), Vector2(x0 + w + sk, y), Vector2(x0 + w, y + h), Vector2(x0, y + h)])

	func _draw() -> void:
		if reveal <= 0.001:
			return
		var f: Font = font if font else ThemeDB.fallback_font
		var k := clampf(size.y / 1080.0, 0.6, 2.0)
		var a := reveal
		var w := clampf(size.x * 0.42, 460.0, 920.0)
		var h := 92.0 * k
		var sk := h * 0.14
		var x := (size.x - w) * 0.5
		var y := 34.0 * k - (1.0 - reveal) * 40.0 * k
		if shake > 0.0:
			x += randf_range(-1.0, 1.0) * 3.0 * k * shake
		var alert := parry_cue or stagger
		var blink := fmod(_t, 0.2) < 0.12 if parry_cue else fmod(_t, 0.5) < 0.35
		# panel
		var body := PackedVector2Array([Vector2(x + sk, y), Vector2(x + w, y), Vector2(x + w - sk, y + h), Vector2(x, y + h)])
		draw_colored_polygon(body, _c(PANEL.lerp(Color(1, 1, 1, 0.95), flash * 0.3), a))
		var bc := BORDER.lerp(ACCENT, maxf(flash, beat * 0.7))
		if alert and blink:
			bc = GOLD
		draw_polyline(PackedVector2Array([body[0], body[1], body[2], body[3], body[0]]), _c(bc, a), (1.5 + beat * 1.5) * k, true)
		draw_colored_polygon(PackedVector2Array([Vector2(x + sk, y), Vector2(x + sk + 9.0 * k, y), Vector2(x + 9.0 * k, y + h), Vector2(x, y + h)]), _c(ACCENT, a))
		# teks: label kecil redup di atas, nama besar di bawahnya (sama seperti "HP" + angka)
		var tx := x + 40.0 * k
		var ls := int(15.0 * k)
		var ns := int(36.0 * k)
		draw_string(f, Vector2(tx + sk * 0.5, y + h * 0.33), "HOSTILE UNIT", HORIZONTAL_ALIGNMENT_LEFT, -1, ls, _c(DIM, a))
		draw_string(f, Vector2(tx, y + h * 0.8), title, HORIZONTAL_ALIGNMENT_LEFT, -1, ns, _c(TEXT.lerp(Color.WHITE, flash * 0.6), a))
		var name_w := f.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, ns).x
		# bar: satu bar utuh, ujung miring, sekat miring tipis (bukan potongan terpisah)
		var bx := tx + maxf(name_w, 150.0 * k) + 34.0 * k
		var bw := (x + w - sk - 30.0 * k) - bx
		var bh := 36.0 * k
		var by := y + (h - bh) * 0.5
		var bsk := bh * 0.3
		var wb := bw - bsk
		draw_colored_polygon(_para(bx, wb, by, bh, bsk), _c(Color(0, 0, 0, 0.55), a))
		var gw := wb * clampf(ghost * boot, 0.0, 1.0)
		if gw > 1.0:
			draw_colored_polygon(_para(bx, gw, by, bh, bsk), _c(Color(0.42, 0.13, 0.1, 0.95), a))
		var fw := wb * clampf(frac * boot, 0.0, 1.0)
		if fw > 1.0:
			draw_colored_polygon(_para(bx, fw, by, bh, bsk), _c(RED.lerp(Color(1.0, 0.88, 0.78), flash), a))
		var n := maxi(segments, 1)
		for i in range(1, n):
			var cx := bx + wb * float(i) / float(n)
			draw_line(Vector2(cx + bsk, by), Vector2(cx, by + bh), _c(Color("1c2828"), a), 3.0 * k)
		var hp_txt := "%d / %d" % [int(ceil(frac * max_hp * boot)), int(max_hp)]
		draw_string(f, Vector2(bx, y + h - 9.0 * k), hp_txt, HORIZONTAL_ALIGNMENT_RIGHT, wb, int(13.0 * k), _c(DIM, 0.85 * a))
		# tanda parry / stagger di bawah panel
		if alert and blink:
			var txt := "[ PARRY ]" if parry_cue else "STAGGERED"
			draw_string(f, Vector2(x, y + h + 24.0 * k), txt, HORIZONTAL_ALIGNMENT_CENTER, w, int(17.0 * k), _c(GOLD, a))
