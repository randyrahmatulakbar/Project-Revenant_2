extends Node
## Musik boss fight "You Can't Run From Me" + efek UI yang mengikuti struktur lagunya.
##
## Hasil analisis lagu: 95 BPM (4/4), 1 bar = 2.526 detik, total 90 bar (3:47) + ekor sunyi.
## Lagu dibagi 12 bagian (lihat SECTIONS). Tiap bagian punya intensitas & jenis yang mengatur efek:
##   calm  = tenang (intro, breakdown)  -> letterbox sinematik, vignette gelap, tanpa kilat
##   build = naik pelan                  -> letterbox melonggar, denyut makin kuat
##   hit   = verse / tekanan             -> vignette merah berdenyut tiap beat, spektrum
##   drop  = drop penuh                  -> kilat putih, glitch, gelombang kejut, banner
## Di semua bagian: denyut tiap beat, tanda 4 beat per bar, equalizer asli dari audio (spektrum), sudut bracket.
##
## Dibuat & dikontrol oleh boss_mecha.gd (tidak perlu masuk scene). File mp3 taruh di res://sfx/.

signal beat(n: int, in_bar: int)         # tiap beat; in_bar 0..3 (0 = downbeat / awal bar)
signal bar_started(n: int)
signal section_changed(index: int, section_name: String)

const BPM := 95.0
const BEAT := 60.0 / BPM
const BAR := BEAT * 4.0
const LOOP_FROM := 6.0 * BAR             # kalau lagu habis sebelum boss mati, ulang dari drop pertama
const SONG_END := 90.0 * BAR             # setelah ini hanya sunyi
const BANDS := 32
const BUS_NAME := "BossMusicFX"

## [bar ke-, nama, intensitas 0..1, jenis]  (posisi bar dari analisis energi lagu)
const SECTIONS := [
	[0, "SYSTEM ALERT", 0.20, "calm"],
	[6, "ENGAGE", 0.90, "drop"],
	[18, "LOCKDOWN", 0.55, "hit"],
	[26, "OVERRIDE", 1.00, "drop"],
	[34, "PURSUIT", 0.80, "hit"],
	[46, "SUPPRESSION", 0.70, "hit"],
	[54, "OVERDRIVE", 1.00, "drop"],
	[62, "SYSTEM FAILURE", 0.30, "calm"],
	[66, "REBOOT", 0.45, "build"],
	[70, "FINAL PROTOCOL", 0.85, "hit"],
	[79, "LAST STAND", 1.00, "drop"],
	[86, "TERMINATION", 0.80, "hit"],
]

var stream_path := "res://sfx/you_cant_run_from_me.mp3"
var volume_db := -3.0
var use_fx := true
var beat_offset := 0.0                   # geser sinkron beat (detik). Kalau denyut terasa telat, isi negatif; kecepatan: coba -0.05
var font: Font

var _player: AudioStreamPlayer
var _fx: Fx
var _layer: CanvasLayer
var _spec: AudioEffectSpectrumAnalyzerInstance
var _bands := PackedFloat32Array()
var _bass := 0.0
var _beat := -999
var _section := -1
var _last_pos := 0.0
var _stopping := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if not ResourceLoader.exists(stream_path):
		push_warning("BossMusic: file lagu tidak ketemu: %s (taruh mp3 di res://sfx/)" % stream_path)
		set_process(false)
		return
	var st = load(stream_path)
	if st is AudioStreamMP3:
		st = st.duplicate()
		st.loop = true
		st.loop_offset = LOOP_FROM
	_bands.resize(BANDS)
	_setup_bus()
	_player = AudioStreamPlayer.new()
	_player.stream = st
	_player.bus = BUS_NAME if AudioServer.get_bus_index(BUS_NAME) != -1 else &"Master"
	_player.volume_db = -45.0
	add_child(_player)
	_player.play()
	create_tween().tween_property(_player, "volume_db", volume_db, 1.2)
	if use_fx:
		if font == null and ResourceLoader.exists("res://font/Rajdhani-Bold.ttf"):
			font = load("res://font/Rajdhani-Bold.ttf")
		_layer = CanvasLayer.new()
		_layer.layer = 14                # di bawah health bar boss (15)
		add_child(_layer)
		_fx = Fx.new()
		_fx.font = font
		_fx.bands = _bands
		_layer.add_child(_fx)


func _exit_tree() -> void:
	var i := AudioServer.get_bus_index(BUS_NAME)
	if i != -1:
		AudioServer.remove_bus(i)


# Bus khusus supaya bisa dipasang analyzer spektrum. Mengalir ke bus "Music" kalau proyekmu punya, kalau tidak ke Master.
func _setup_bus() -> void:
	if AudioServer.get_bus_index(BUS_NAME) != -1:
		return
	AudioServer.add_bus()
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, BUS_NAME)
	AudioServer.set_bus_send(idx, "Music" if AudioServer.get_bus_index("Music") != -1 else "Master")
	var eff := AudioEffectSpectrumAnalyzer.new()
	eff.buffer_length = 0.1
	AudioServer.add_bus_effect(idx, eff)
	_spec = AudioServer.get_bus_effect_instance(idx, 0) as AudioEffectSpectrumAnalyzerInstance


# Posisi lagu yang sudah dikoreksi latensi audio supaya denyut pas dengan yang terdengar
func _clock() -> float:
	if _player == null or not _player.playing:
		return _last_pos
	var t := _player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	_last_pos = maxf(t, 0.0)
	return _last_pos


func _process(delta: float) -> void:
	if _player == null:
		return
	var pos := _clock()
	if pos >= SONG_END and not _stopping:
		_player.seek(LOOP_FROM)
		pos = LOOP_FROM
	# beat & bar
	var b := floori((pos - beat_offset) / BEAT)
	if b != _beat:
		_beat = b
		var ib := posmod(b, 4)
		beat.emit(b, ib)
		if ib == 0:
			bar_started.emit(b / 4)
		if _fx != null:
			_fx.on_beat(ib)
	# bagian lagu
	var bar_f := pos / BAR
	var idx := 0
	for i in SECTIONS.size():
		if bar_f >= float(SECTIONS[i][0]):
			idx = i
	if idx != _section:
		_section = idx
		var s: Array = SECTIONS[idx]
		section_changed.emit(idx, s[1])
		if _fx != null:
			_fx.on_section(idx, SECTIONS.size(), s[1], s[2], s[3])
	_analyze(delta)
	if _fx != null:
		_fx.bass = _bass


# Spektrum asli dari audio: 32 pita (40 Hz - 12 kHz, skala log), naik cepat turun pelan
func _analyze(delta: float) -> void:
	if _spec == null:
		var bi := AudioServer.get_bus_index(BUS_NAME)
		if bi != -1:
			_spec = AudioServer.get_bus_effect_instance(bi, 0) as AudioEffectSpectrumAnalyzerInstance
		if _spec == null:
			return
	var lo := 40.0
	var hi := 12000.0
	var sum_bass := 0.0
	for i in BANDS:
		var f0 := lo * pow(hi / lo, float(i) / float(BANDS))
		var f1 := lo * pow(hi / lo, float(i + 1) / float(BANDS))
		var m := _spec.get_magnitude_for_frequency_range(f0, f1).length()
		var v := clampf((linear_to_db(m + 0.000001) + 58.0) / 46.0, 0.0, 1.0)
		var rate := 24.0 if v > _bands[i] else 7.0
		_bands[i] = lerpf(_bands[i], v, 1.0 - exp(-delta * rate))
		if i < 5:
			sum_bass += _bands[i]
	_bass = sum_bass / 5.0


# ---------- dipanggil boss ----------
func impact(power: float = 1.0) -> void:
	if _fx != null:
		_fx.impact(power)


func parry_hit() -> void:
	if _fx != null:
		_fx.parry_hit()


func hurt() -> void:
	if _fx != null:
		_fx.hurt()


func boss_down() -> void:
	if _fx != null:
		_fx.show_banner("UNIT OFFLINE", "TARGET DESTROYED", true)
		_fx.flash_col = Color.WHITE
		_fx.flash = 1.0
		_fx.glitch = 1.0
		_fx.target_intensity = 0.1
		_fx.kind = "calm"
	stop_music(3.0)


func stop_music(fade := 1.5) -> void:
	if _stopping:
		return
	_stopping = true
	if _player != null:
		var tw := create_tween()
		tw.tween_property(_player, "volume_db", -50.0, fade)
		tw.tween_interval(1.5)                       # beri waktu overlay UI memudar
		tw.tween_callback(queue_free)
	else:
		queue_free()
	if _fx != null:
		get_tree().create_timer(maxf(fade - 0.5, 0.3)).timeout.connect(_fx.finish)


## Overlay UI. Bahasa visual sama dengan HUD game: jajargenjang miring, border tipis, strip salmon, huruf Rajdhani.
class Fx extends Control:
	const ACCENT := Color("dea68a")
	const BORDER := Color("7d6354")
	const PANEL := Color("1c2828ee")
	const TEXT := Color("eadccf")
	const DIM := Color(0.788, 0.604, 0.494)
	const RED := Color(0.78, 0.2, 0.17)
	const GOLD := Color(1.0, 0.85, 0.35)
	const BANNER_LEN := 2.6

	var font: Font
	var bands := PackedFloat32Array()
	var bass := 0.0
	var intensity := 0.2
	var target_intensity := 0.2
	var kind := "calm"
	var beat_in_bar := 0
	var pulse := 0.0
	var bar_pulse := 0.0
	var letterbox := 0.0
	var flash := 0.0
	var flash_col := Color.WHITE
	var glitch := 0.0
	var sec_idx := 0
	var sec_total := 1
	var sec_name := ""
	var banner_t := -1.0
	var banner_small := ""
	var banner_big := ""
	var banner_hot := false
	var alpha := 0.0
	var _hurt := 0.0
	var _rings: Array = []               # [umur 0..1, kekuatan, warna]
	var _fading := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func on_beat(in_bar: int) -> void:
		beat_in_bar = in_bar
		pulse = 1.0
		if in_bar == 0:
			bar_pulse = 1.0

	func on_section(idx: int, total: int, nm: String, inten: float, knd: String) -> void:
		sec_idx = idx
		sec_total = total
		sec_name = nm
		target_intensity = inten
		kind = knd
		show_banner("SEQUENCE %02d / %02d" % [idx + 1, total], nm, knd == "drop")
		match knd:
			"drop":
				flash_col = Color.WHITE
				flash = 0.9
				glitch = 1.0
				_ring(1.3, ACCENT)
				_ring(0.8, RED)
			"hit":
				flash_col = ACCENT
				flash = 0.3
				glitch = 0.5
				_ring(0.7, ACCENT)

	func show_banner(small: String, big: String, hot: bool) -> void:
		banner_small = small
		banner_big = big
		banner_hot = hot
		banner_t = 0.0

	func impact(power: float) -> void:
		_ring(power, ACCENT)
		flash_col = ACCENT
		flash = maxf(flash, 0.25 * power)
		glitch = maxf(glitch, 0.4 * power)

	func parry_hit() -> void:
		_ring(1.1, GOLD)
		flash_col = GOLD
		flash = 0.55
		glitch = 0.3

	func hurt() -> void:
		_hurt = 1.0

	func finish() -> void:
		_fading = true

	func _ring(power: float, col: Color) -> void:
		_rings.append([0.0, power, col])

	func _process(d: float) -> void:
		alpha = move_toward(alpha, 0.0 if _fading else 1.0, d * (0.8 if _fading else 1.5))
		intensity = lerpf(intensity, target_intensity, 1.0 - exp(-d * 2.5))
		pulse = maxf(pulse - d * 3.2, 0.0)
		bar_pulse = maxf(bar_pulse - d * 1.8, 0.0)
		flash = move_toward(flash, 0.0, d * 2.4)
		glitch = move_toward(glitch, 0.0, d * 2.2)
		_hurt = move_toward(_hurt, 0.0, d * 2.0)
		var lb := 0.0
		if kind == "calm":
			lb = 1.0
		elif kind == "build":
			lb = 0.45
		letterbox = lerpf(letterbox, lb, 1.0 - exp(-d * 2.5))
		if banner_t >= 0.0:
			banner_t += d
			if banner_t > BANNER_LEN:
				banner_t = -1.0
		for i in range(_rings.size() - 1, -1, -1):
			_rings[i][0] += d * 1.6
			if _rings[i][0] >= 1.0:
				_rings.remove_at(i)
		queue_redraw()
		if _fading and alpha <= 0.0:
			queue_free()

	func _draw() -> void:
		var a := alpha
		if a <= 0.001:
			return
		var f: Font = font if font else ThemeDB.fallback_font
		var W := size.x
		var H := size.y
		var k := clampf(H / 1080.0, 0.6, 2.0)
		var p := maxf(pulse, bass * 0.9)

		# 1) vignette: hitam sinematik saat tenang, merah saat intens; berdenyut tiap beat
		var hot := smoothstep(0.3, 0.9, intensity)
		var vc := Color(0.02, 0.0, 0.0).lerp(RED, hot)
		var amp := 0.16 + 0.30 * intensity + (0.20 * p + 0.22 * bar_pulse) * intensity + 0.5 * _hurt
		vc.a = clampf(amp, 0.0, 0.85) * a
		var v0 := Color(vc.r, vc.g, vc.b, 0.0)
		var ex := W * 0.17
		var ey := H * 0.24
		draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(ex, 0), Vector2(ex, H), Vector2(0, H)]), PackedColorArray([vc, v0, v0, vc]))
		draw_polygon(PackedVector2Array([Vector2(W - ex, 0), Vector2(W, 0), Vector2(W, H), Vector2(W - ex, H)]), PackedColorArray([v0, vc, vc, v0]))
		draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(W, 0), Vector2(W, ey), Vector2(0, ey)]), PackedColorArray([vc, vc, v0, v0]))
		draw_polygon(PackedVector2Array([Vector2(0, H - ey), Vector2(W, H - ey), Vector2(W, H), Vector2(0, H)]), PackedColorArray([v0, v0, vc, vc]))

		# 2) equalizer asli dari audio di tepi bawah (batang miring "/")
		var n := bands.size()
		if n > 0:
			var bw := W / float(n)
			var maxh := 78.0 * k * (0.45 + 0.55 * intensity)
			var sk := 9.0 * k
			for i in n:
				var v := bands[i]
				var hg := maxf(v * maxh, 2.0 * k)
				var x0 := float(i) * bw
				var col := ACCENT.lerp(RED, clampf(v * 1.2, 0.0, 1.0))
				col.a = (0.08 + 0.34 * v) * clampf(0.35 + intensity, 0.0, 1.0) * a
				draw_colored_polygon(PackedVector2Array([Vector2(x0 + sk, H - hg), Vector2(x0 + bw * 0.72 + sk, H - hg), Vector2(x0 + bw * 0.72, H), Vector2(x0, H)]), col)

		# 3) bracket di empat sudut: "menarik" masuk saat beat
		var m := 12.0 * k
		var L := (44.0 + 26.0 * p * intensity) * k
		var bc := ACCENT.lerp(RED, hot)
		bc.a = (0.22 + 0.5 * p * intensity + 0.25 * bar_pulse) * a
		var th := 2.0 * k
		draw_polyline(PackedVector2Array([Vector2(m, m + L), Vector2(m, m), Vector2(m + L, m)]), bc, th)
		draw_polyline(PackedVector2Array([Vector2(W - m - L, m), Vector2(W - m, m), Vector2(W - m, m + L)]), bc, th)
		draw_polyline(PackedVector2Array([Vector2(m, H - m - L), Vector2(m, H - m), Vector2(m + L, H - m)]), bc, th)
		draw_polyline(PackedVector2Array([Vector2(W - m - L, H - m), Vector2(W - m, H - m), Vector2(W - m, H - m - L)]), bc, th)

		# 4) letterbox sinematik di bagian tenang
		if letterbox > 0.01:
			var lh := H * 0.075 * letterbox
			draw_rect(Rect2(0, 0, W, lh), Color(0, 0, 0, 0.94 * a))
			draw_rect(Rect2(0, H - lh, W, lh), Color(0, 0, 0, 0.94 * a))
			var lc := ACCENT
			lc.a = 0.5 * letterbox * a
			draw_line(Vector2(0, lh), Vector2(W, lh), lc, 1.5 * k)
			draw_line(Vector2(0, H - lh), Vector2(W, H - lh), lc, 1.5 * k)

		# 5) gelombang kejut dari tengah layar (banting lantai, parry, drop)
		var c0 := size * 0.5
		for r in _rings:
			var t: float = r[0]
			var e := 1.0 - pow(1.0 - t, 3.0)
			var rc: Color = r[2]
			rc.a = (1.0 - t) * 0.55 * a
			draw_arc(c0, lerpf(24.0 * k, H * 0.62 * float(r[1]), e), 0.0, TAU, 72, rc, maxf((1.0 - t) * 5.0 * k, 1.0), true)

		# 6) tanda beat 1-2-3-4 + nama bagian lagu, di atas health bar boss (posisi sama dengan BossBar)
		var pw := clampf(W * 0.42, 460.0, 920.0)
		var px := (W - pw) * 0.5
		var py := 34.0 * k
		var pks := 92.0 * k * 0.14
		var pipw := 28.0 * k
		var piph := 6.0 * k
		var gap := 7.0 * k
		for i in 4:
			var x0 := px + pw - 4.0 * (pipw + gap) + float(i) * (pipw + gap)
			var lit := i == beat_in_bar
			var pcol := RED if i == 0 else ACCENT
			pcol.a = ((0.35 + 0.65 * pulse) if lit else 0.16) * a
			var y0 := py - 15.0 * k
			draw_colored_polygon(PackedVector2Array([Vector2(x0 + 4.0 * k, y0), Vector2(x0 + pipw + 4.0 * k, y0), Vector2(x0 + pipw, y0 + piph), Vector2(x0, y0 + piph)]), pcol)
		if sec_name != "":
			draw_string(f, Vector2(px + pks + 2.0 * k, py - 7.0 * k), "%02d  //  %s" % [sec_idx + 1, sec_name], HORIZONTAL_ALIGNMENT_LEFT, -1, int(14.0 * k), Color(DIM.r, DIM.g, DIM.b, 0.9 * a))

		# 7) banner nama bagian: meluncur dari kiri, tahan, keluar
		if banner_t >= 0.0:
			var tin := clampf(banner_t / 0.35, 0.0, 1.0)
			var tout := clampf((BANNER_LEN - banner_t) / 0.4, 0.0, 1.0)
			var s := 1.0 - pow(1.0 - tin, 3.0)
			var bw2 := 470.0 * k
			var bh := 88.0 * k
			var sk2 := bh * 0.14
			var bx := 36.0 * k - (1.0 - s) * (bw2 + 60.0 * k) - (1.0 - tout) * (bw2 + 60.0 * k)
			var by := H * 0.30
			var body := PackedVector2Array([Vector2(bx + sk2, by), Vector2(bx + bw2, by), Vector2(bx + bw2 - sk2, by + bh), Vector2(bx, by + bh)])
			draw_colored_polygon(body, Color(PANEL.r, PANEL.g, PANEL.b, PANEL.a * a))
			var bcol := RED if banner_hot else BORDER
			draw_polyline(PackedVector2Array([body[0], body[1], body[2], body[3], body[0]]), Color(bcol.r, bcol.g, bcol.b, a), 1.5 * k, true)
			draw_colored_polygon(PackedVector2Array([Vector2(bx + sk2, by), Vector2(bx + sk2 + 9.0 * k, by), Vector2(bx + 9.0 * k, by + bh), Vector2(bx, by + bh)]), Color(ACCENT.r, ACCENT.g, ACCENT.b, a))
			var tx := bx + 38.0 * k
			draw_string(f, Vector2(tx + sk2 * 0.5, by + bh * 0.34), banner_small, HORIZONTAL_ALIGNMENT_LEFT, -1, int(15.0 * k), Color(DIM.r, DIM.g, DIM.b, a))
			draw_string(f, Vector2(tx, by + bh * 0.80), banner_big, HORIZONTAL_ALIGNMENT_LEFT, -1, int(36.0 * k), Color(TEXT.r, TEXT.g, TEXT.b, a))

		# 8) kilat layar + garis glitch
		if flash > 0.01:
			draw_rect(Rect2(0, 0, W, H), Color(flash_col.r, flash_col.g, flash_col.b, flash * 0.32 * a))
		if glitch > 0.05:
			var cnt := int(2.0 + glitch * 7.0)
			for i in cnt:
				var gc: Color = [ACCENT, RED, Color.WHITE][randi() % 3]
				gc.a = 0.16 * glitch * a
				draw_rect(Rect2(randf() * W * 0.7, randf() * H, randf_range(0.15, 0.55) * W, randf_range(1.5, 9.0) * k), gc)
