extends RefCounted
## Pembuat animasi serangan boss mecha (rig Auto-Rig Pro: spine_01_x_, arm_stretch_l_, thigh_stretch_l_, ...).
## Dipakai boss_mecha.gd:  MechaAnims.new().build(boss, skeleton, anim_root) -> AnimationLibrary
##
## Cara kerja: tiap pose ditulis sebagai ARAH anggota badan di ruang boss (kanan = +X, atas = +Y, depan = -Z).
## Script menghitung rotasi tulang (FK) + IK kaki (kaki tetap menapak saat badan merunduk), lalu menyimpannya
## sebagai keyframe Animation. Hasilnya clip baru di library "boss" (animasi "Motion" bawaan model tidak diubah).
## Clip: slam_windup, slam_strike, slam_recover, aim, recoil, jump_crouch, jump_air, jump_land, stagger (loop), death
##
## Arah lengan ditulis Vector3(samping, atas, depan): samping + = menjauh dari badan, depan + = ke arah hadap boss.

const SPINE := ["spine_01_x_", "spine_02_x_", "spine_03_x_", "spine_04_x_", "spine_05_x_"]
const NEEDED := [
	"root_x_", "neck_x_", "head_x_",
	"arm_stretch_l_", "arm_stretch_r_", "forearm_stretch_l_", "forearm_stretch_r_", "hand_l_", "hand_r_",
	"thigh_stretch_l_", "thigh_stretch_r_", "leg_stretch_l_", "leg_stretch_r_", "foot_l_", "foot_r_",
]
# tulang yang ditulis ke setiap keyframe (tangan/jari ikut lengan bawah)
const POSED := [
	"root_x_", "spine_01_x_", "spine_02_x_", "spine_03_x_", "spine_04_x_", "spine_05_x_", "neck_x_", "head_x_",
	"arm_stretch_l_", "arm_stretch_r_", "forearm_stretch_l_", "forearm_stretch_r_",
	"thigh_stretch_l_", "thigh_stretch_r_", "leg_stretch_l_", "leg_stretch_r_", "foot_l_", "foot_r_",
]

var _sk: Skeleton3D
var _n := 0
var _par := []
var _rq := []          # rotasi lokal rest
var _rp := []          # posisi lokal rest
var _grq := []         # rotasi global rest (ruang skeleton)
var _grp := []         # posisi global rest (ruang skeleton)
var _lq := []          # rotasi lokal pose yang sedang dihitung
var _lp := []
var _rot_sb := Quaternion.IDENTITY   # rotasi ruang skeleton terhadap ruang boss
var _sk_scale := 1.0                 # meter per satuan skeleton
var _side := {}                      # "l"/"r" -> +1 (kanan boss) / -1 (kiri boss)
var _b := {}                         # awalan nama -> index tulang


func build(boss: Node3D, skel: Skeleton3D, anim_root: Node) -> AnimationLibrary:
	_sk = skel
	_n = skel.get_bone_count()
	if _n == 0:
		return null
	var sk_in_boss := boss.global_transform.basis.inverse() * skel.global_transform.basis
	_sk_scale = absf(sk_in_boss.get_scale().x)
	_rot_sb = sk_in_boss.orthonormalized().get_rotation_quaternion()
	for i in _n:
		_par.append(skel.get_bone_parent(i))
		var r := skel.get_bone_rest(i)
		_rq.append(r.basis.orthonormalized().get_rotation_quaternion())
		_rp.append(r.origin)
		var g := skel.get_bone_global_rest(i)
		_grq.append(g.basis.orthonormalized().get_rotation_quaternion())
		_grp.append(g.origin)
	for key in NEEDED + SPINE:
		var k := _find(key)
		if k < 0:
			push_warning("MechaAnims: tulang '%s...' tidak ketemu, animasi serangan dilewati" % key)
			return null
		_b[key] = k
	for s in ["l", "r"]:
		var a: int = _b["arm_stretch_%s_" % s]
		var pb: Vector3 = _rot_sb * (_grp[a] as Vector3)
		_side[s] = 1.0 if pb.x > 0.0 else -1.0

	var path := str(anim_root.get_path_to(skel))
	var lib := AnimationLibrary.new()
	var clips := _clips()
	for nm in clips:
		var c: Array = clips[nm]
		lib.add_animation(nm, _make(c[0], c[1], c[2], path))
	return lib


# ---------- DAFTAR CLIP ----------
# Format: "nama": [panjang detik, loop?, [[waktu, pose], ...]]
# Pose: drop (badan turun, meter), spine (condong depan, derajat; minus = ke belakang), head (tunduk, derajat),
#       twist / roll (derajat), foot (Vector3, y = angkat kaki, z = geser ke depan, meter), arms {"R": [atas, bawah], "L": [...]}
#       Pose kosong {} = posisi rest. Tulang yang tidak disebut di pose ikut posisi rest.
func _clips() -> Dictionary:
	var up_mid := _both([Vector3(0.45, 0.85, 0.0), Vector3(0.25, 0.95, 0.1)])
	var up_full := _both([Vector3(0.3, 1.0, 0.15), Vector3(0.12, 1.0, 0.2)])
	var smash := _both([Vector3(0.12, -1.0, 0.45), Vector3(0.05, -1.0, 0.35)])
	var limp := _both([Vector3(0.35, -0.95, 0.05), Vector3(0.25, -1.0, 0.1)])
	var back := _both([Vector3(0.3, -0.55, -0.6), Vector3(0.2, -0.6, -0.5)])
	var air_up := _both([Vector3(0.3, 0.8, 0.5), Vector3(0.2, 0.8, 0.6)])
	var air_fwd := _both([Vector3(0.3, 0.2, 0.9), Vector3(0.15, 0.1, 1.0)])
	var aim_arms := {
		"R": [Vector3(0.3, 0.12, 0.95), Vector3(0.08, 0.1, 1.0)],     # lengan "senjata": lurus ke depan
		"L": [Vector3(0.55, -0.25, 0.6), Vector3(0.3, -0.15, 0.8)],   # lengan penahan
	}
	var kick_arms := {
		"R": [Vector3(0.3, 0.45, 0.85), Vector3(0.08, 0.5, 0.9)],     # hentakan ke atas saat menembak
		"L": aim_arms["L"],
	}

	var rest := {}
	var wind1 := {"drop": 0.1, "spine": -10.0, "head": -4.0, "arms": up_mid}
	var raised := {"drop": 0.2, "spine": -20.0, "head": -8.0, "arms": up_full}
	var raised2 := {"drop": 0.25, "spine": -23.0, "head": -9.0, "arms": up_full}
	var impact := {"drop": 0.8, "spine": 45.0, "head": 8.0, "arms": smash}
	var impact2 := {"drop": 0.85, "spine": 47.0, "head": 8.0, "arms": smash}
	var aim := {"drop": 0.05, "spine": 6.0, "arms": aim_arms}
	var recoil := {"drop": 0.05, "spine": 2.0, "arms": kick_arms}
	var crouch := {"drop": 0.6, "spine": 28.0, "head": 5.0, "arms": back}
	var launch := {"foot": Vector3(0.0, 0.1, 0.0), "spine": 8.0, "arms": air_up}
	var tuck := {"foot": Vector3(0.0, 0.45, 0.0), "spine": 12.0, "arms": air_fwd}
	var reach := {"foot": Vector3(0.0, 0.25, 0.0), "spine": 5.0, "arms": air_up}
	var landed := {"drop": 0.75, "spine": 40.0, "head": 8.0, "arms": smash}
	var stag_a := {"drop": 0.25, "spine": 28.0, "head": 25.0, "roll": -6.0, "arms": limp}
	var stag_b := {"drop": 0.25, "spine": 28.0, "head": 25.0, "roll": 6.0, "arms": limp}
	var die1 := {"drop": 0.3, "spine": 25.0, "head": 15.0, "roll": 5.0, "arms": limp}
	var die2 := {"drop": 0.9, "spine": 50.0, "head": 20.0, "roll": 8.0, "arms": limp}
	var die3 := {"drop": 1.0, "spine": 58.0, "head": 22.0, "roll": 10.0, "arms": limp}

	return {
		"slam_windup": [1.0, false, [[0.0, rest], [0.3, wind1], [0.55, raised], [0.8, raised2], [1.0, raised]]],
		"slam_strike": [0.3, false, [[0.0, raised], [0.12, impact], [0.3, impact2]]],
		"slam_recover": [0.8, false, [[0.0, impact2], [0.8, rest]]],
		"aim": [0.4, false, [[0.0, rest], [0.4, aim]]],
		"recoil": [0.28, false, [[0.0, aim], [0.06, recoil], [0.28, aim]]],
		"jump_crouch": [0.6, false, [[0.0, rest], [0.6, crouch]]],
		"jump_air": [1.0, false, [[0.0, launch], [0.35, tuck], [0.75, tuck], [1.0, reach]]],
		"jump_land": [0.7, false, [[0.0, landed], [0.15, landed], [0.7, rest]]],
		"stagger": [1.6, true, [[0.0, stag_a], [0.8, stag_b], [1.6, stag_a]]],
		"death": [1.8, false, [[0.0, rest], [0.5, die1], [1.1, die2], [1.8, die3]]],
	}


func _both(a: Array) -> Dictionary:
	return {"R": a, "L": a}


# ---------- BIKIN ANIMATION ----------
func _make(length: float, loop: bool, keys: Array, skel_path: String) -> Animation:
	var anim := Animation.new()
	anim.length = length
	anim.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	var tracks := {}
	var prev := {}
	for key in POSED:
		var t := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(t, NodePath("%s:%s" % [skel_path, _sk.get_bone_name(_b[key])]))
		tracks[key] = t
	var hips: int = _b["root_x_"]
	var pt := anim.add_track(Animation.TYPE_POSITION_3D)
	anim.track_set_path(pt, NodePath("%s:%s" % [skel_path, _sk.get_bone_name(hips)]))
	for kf in keys:
		var time: float = kf[0]
		_solve(kf[1])
		for key in POSED:
			var q: Quaternion = _lq[_b[key]]
			if prev.has(key) and q.dot(prev[key] as Quaternion) < 0.0:
				q = -q
			prev[key] = q
			anim.rotation_track_insert_key(tracks[key], time, q)
		anim.position_track_insert_key(pt, time, _lp[hips] as Vector3)
	return anim


# ---------- SOLVER POSE ----------
func _solve(p: Dictionary) -> void:
	_lq = _rq.duplicate()
	_lp = _rp.duplicate()

	# badan turun (hips)
	var drop: float = p.get("drop", 0.0)
	var hips: int = _b["root_x_"]
	if drop != 0.0:
		var d_s := _to_s_dir(Vector3(0.0, -drop, 0.0)) / _sk_scale
		var pq := _fk_q(_par[hips]) if _par[hips] >= 0 else Quaternion.IDENTITY
		_lp[hips] = (_rp[hips] as Vector3) + pq.inverse() * d_s

	# tulang belakang + kepala
	var sp: float = p.get("spine", 0.0)
	var tw: float = p.get("twist", 0.0)
	var ro: float = p.get("roll", 0.0)
	var hd: float = p.get("head", 0.0)
	if sp != 0.0 or tw != 0.0 or ro != 0.0 or hd != 0.0:
		for k in 5:
			var f := float(k + 1) / 5.0
			_set_world(_b[SPINE[k]], _tot(sp * f, tw * f, ro * f))
		_set_world(_b["neck_x_"], _tot(sp + hd * 0.4, tw, ro))
		_set_world(_b["head_x_"], _tot(sp + hd, tw, ro))

	# lengan
	if p.has("arms"):
		var arms: Dictionary = p["arms"]
		for s in ["l", "r"]:
			var sd: float = _side[s]
			var spec: Array = arms["R" if sd > 0.0 else "L"]
			var a: int = _b["arm_stretch_%s_" % s]
			var f: int = _b["forearm_stretch_%s_" % s]
			var h: int = _b["hand_%s_" % s]
			_aim(a, f, _to_s_dir(_dir(sd, spec[0])))
			_aim(f, h, _to_s_dir(_dir(sd, spec[1])))

	# kaki: IK dua tulang, tumit tetap di titik rest (kecuali "foot" mengangkatnya)
	var foot_off: Vector3 = p.get("foot", Vector3.ZERO)
	if drop != 0.0 or foot_off != Vector3.ZERO:
		for s in ["l", "r"]:
			var t: int = _b["thigh_stretch_%s_" % s]
			var k: int = _b["leg_stretch_%s_" % s]
			var ft: int = _b["foot_%s_" % s]
			var hp := _fk_pos(t)
			var tgt: Vector3 = (_grp[ft] as Vector3) + _to_s_dir(Vector3(0.0, foot_off.y, -foot_off.z)) / _sk_scale
			var l1 := ((_grp[k] as Vector3) - (_grp[t] as Vector3)).length()
			var l2 := ((_grp[ft] as Vector3) - (_grp[k] as Vector3)).length()
			var d := tgt - hp
			var dist := clampf(d.length(), absf(l1 - l2) + 0.001, l1 + l2 - 0.001)
			var u := d.normalized()
			var along := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
			var h2 := sqrt(maxf(l1 * l1 - along * along, 0.0))
			var pole := _to_s_dir(Vector3(0.0, 0.0, -1.0))          # lutut menekuk ke depan
			var v := (pole - u * pole.dot(u)).normalized()
			var kp := hp + u * along + v * h2
			_aim(t, k, kp - hp)
			_aim(k, ft, hp + u * dist - kp)
			_set_world(ft, Quaternion.IDENTITY)                      # telapak tetap rata


func _dir(sd: float, v: Vector3) -> Vector3:
	return Vector3(sd * v.x, v.y, -v.z)


func _tot(lean_deg: float, twist_deg: float, roll_deg: float) -> Quaternion:
	return Quaternion(Vector3(0.0, 0.0, -1.0), deg_to_rad(roll_deg)) \
		* Quaternion(Vector3.UP, deg_to_rad(twist_deg)) \
		* Quaternion(Vector3.RIGHT, -deg_to_rad(lean_deg))


func _to_s_dir(v: Vector3) -> Vector3:
	return _rot_sb.inverse() * v


func _to_s_rot(r: Quaternion) -> Quaternion:
	return _rot_sb.inverse() * r * _rot_sb


func _fk_q(i: int) -> Quaternion:
	var q: Quaternion = _lq[i]
	var p: int = _par[i]
	while p >= 0:
		q = (_lq[p] as Quaternion) * q
		p = _par[p]
	return q


func _fk_pos(i: int) -> Vector3:
	var chain: Array = []
	var k := i
	while k >= 0:
		chain.push_front(k)
		k = _par[k]
	var q := Quaternion.IDENTITY
	var pos := Vector3.ZERO
	for idx in chain:
		pos += q * (_lp[idx] as Vector3)
		q = q * (_lq[idx] as Quaternion)
	return pos


# orientasi dunia tulang = rotasi (di ruang boss) x orientasi rest
func _set_world(i: int, r_boss: Quaternion) -> void:
	var g := _to_s_rot(r_boss) * (_grq[i] as Quaternion)
	var pq := _fk_q(_par[i]) if _par[i] >= 0 else Quaternion.IDENTITY
	_lq[i] = pq.inverse() * g


# putar tulang i supaya arah ke tulang anak c menghadap t_s (ruang skeleton)
func _aim(i: int, c: int, t_s: Vector3) -> void:
	var rd: Vector3 = (_grp[c] as Vector3) - (_grp[i] as Vector3)
	if rd.length() < 0.0001 or t_s.length() < 0.0001:
		return
	var g := Quaternion(rd.normalized(), t_s.normalized()) * (_grq[i] as Quaternion)
	var pq := _fk_q(_par[i]) if _par[i] >= 0 else Quaternion.IDENTITY
	_lq[i] = pq.inverse() * g


func _find(prefix: String) -> int:
	for i in _n:
		var nm := _sk.get_bone_name(i)
		if nm.begins_with(prefix) and not nm.ends_with("scaleCompensation"):
			return i
	return -1
