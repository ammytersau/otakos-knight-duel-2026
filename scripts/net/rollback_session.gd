class_name RollbackSession
extends RefCounted
## GGPO-style rollback netcode for a 2-player DuelSim.
##
## * Only inputs travel over the network. Every packet repeats all inputs the
##   peer has not acknowledged yet, so lost or reordered packets do no harm.
## * Local input is applied INPUT_DELAY frames in the future, which hides a
##   little latency without any rollback.
## * Missing remote input is predicted (repeat the last known input). When the
##   real input arrives and differs, the sim is restored to the saved state of
##   that frame and re-simulated up to the present.
## * The local side never runs more than MAX_PREDICTION frames ahead of the
##   last confirmed remote input (it stalls instead), which bounds rollbacks.
## * A side that is consistently ahead skips the occasional frame so both
##   sides stay in step.
## * Checksums of confirmed frames are exchanged to detect desyncs.

const PROTOCOL := 1
const INPUT_DELAY := 2
const MAX_PREDICTION := 8
const SEND_WINDOW := 32
const CHECKSUM_INTERVAL := 30
const PING_INTERVAL_MS := 500
const DISCONNECT_TIMEOUT_MS := 5000
const SKIP_COOLDOWN := 20

const PKT_INPUT := 1
const PKT_CHECKSUM := 2
const PKT_PING := 3
const PKT_PONG := 4
const PKT_QUIT := 5

var sim: DuelSim
var transport: NetTransport
var local_index := 0
var remote_index := 1
## Time-based behaviour (frame skipping, ping, disconnect timeout). Tests that
## step two sessions in lock-step turn this off for repeatability.
var realtime := true

# Progress.
var frame := 0                 ## next frame to simulate
var remote_contig := -1        ## all remote inputs up to this frame are known
var remote_ack := -1           ## remote has all our inputs up to this frame
var remote_frame := 0          ## remote's latest reported frame

# Stats / status for the HUD.
var rtt_ms := 0
var last_rollback := 0         ## frames re-simulated by the latest rollback
var max_rollback_seen := 0
var rollbacks := 0
var stalled := false
var desynced := false
var desync_frame := -1
var remote_quit := false
var disconnected := false
var checksums_matched := 0
## Tests: keep every input ever used (frame -> bits) so a reference run can replay them.
var record_inputs := false
var local_log := {}
var remote_log := {}

var _local_inputs := {}        # frame -> bits
var _remote_inputs := {}       # frame -> bits (confirmed)
var _predicted := {}           # frame -> bits used while the real input was unknown
var _states := {}              # frame -> PackedInt64Array (state before simulating frame)
var _rollback_to := -1
var _next_cs_frame := CHECKSUM_INTERVAL
var _local_cs := {}            # frame -> checksum
var _remote_cs := {}
var _last_recv_ms := 0
var _last_ping_ms := 0
var _ticks_since_skip := 0
var _started_ms := 0


func _init(duel_sim: DuelSim, link: NetTransport, my_index: int) -> void:
	sim = duel_sim
	transport = link
	local_index = my_index
	remote_index = 1 - my_index
	for f in INPUT_DELAY:
		_local_inputs[f] = 0
		local_log[f] = 0
	_started_ms = Time.get_ticks_msec()
	_last_recv_ms = _started_ms


## Call once per 60 Hz tick with this machine's sampled input.
## Returns true if a new frame was simulated.
func tick(local_bits: int) -> bool:
	if disconnected or remote_quit:
		_poll()
		return false
	_poll()
	_do_rollback()

	var target := frame + INPUT_DELAY
	if not _local_inputs.has(target):
		_local_inputs[target] = local_bits & InputBits.MASK
		if record_inputs:
			local_log[target] = local_bits & InputBits.MASK

	var advanced := false
	stalled = frame - remote_contig > MAX_PREDICTION
	if not stalled and not _should_skip():
		_states[frame] = sim.save_state()
		_simulate(frame)
		frame += 1
		advanced = true

	_send_inputs()
	_update_checksums()
	if realtime:
		_maybe_ping()
		if Time.get_ticks_msec() - _last_recv_ms > DISCONNECT_TIMEOUT_MS:
			disconnected = true
	if frame % 30 == 0:
		_prune()
	return advanced


func send_quit() -> void:
	var b := StreamPeerBuffer.new()
	b.put_u8(PKT_QUIT)
	for _i in 3:
		transport.send(b.data_array)


## Input that was (or would be) used for `player` at frame `f`. Used by tests.
func input_for(player: int, f: int) -> int:
	if player == local_index:
		return _local_inputs.get(f, 0)
	return _remote_inputs.get(f, -1)


# ----------------------------------------------------------------------------
# Simulation
# ----------------------------------------------------------------------------

func _simulate(f: int) -> void:
	var local_bits: int = _local_inputs.get(f, 0)
	var remote_bits: int
	if _remote_inputs.has(f):
		remote_bits = _remote_inputs[f]
		_predicted.erase(f)
	else:
		remote_bits = _remote_inputs.get(remote_contig, 0) if remote_contig >= 0 else 0
		_predicted[f] = remote_bits
	if local_index == 0:
		sim.step(local_bits, remote_bits)
	else:
		sim.step(remote_bits, local_bits)


func _do_rollback() -> void:
	if _rollback_to < 0 or _rollback_to >= frame:
		_rollback_to = -1
		return
	if not _states.has(_rollback_to):
		push_error("Rollback state for frame %d missing" % _rollback_to)
		_rollback_to = -1
		return
	sim.load_state(_states[_rollback_to])
	var resim := frame - _rollback_to
	for f in range(_rollback_to, frame):
		_states[f] = sim.save_state()
		_simulate(f)
	last_rollback = resim
	max_rollback_seen = maxi(max_rollback_seen, resim)
	rollbacks += 1
	_rollback_to = -1


## Skip a tick now and then if we are ahead of the remote side.
func _should_skip() -> bool:
	if not realtime:
		return false
	_ticks_since_skip += 1
	var remote_now := remote_frame + int(round(rtt_ms / 2.0 / (1000.0 / 60.0)))
	if frame - remote_now >= 2 and _ticks_since_skip >= SKIP_COOLDOWN:
		_ticks_since_skip = 0
		return true
	return false


# ----------------------------------------------------------------------------
# Network
# ----------------------------------------------------------------------------

func _send_inputs() -> void:
	# Newest local input actually sampled (never send a frame we don't know yet).
	var latest := frame - 1
	while _local_inputs.has(latest + 1):
		latest += 1
	var start := remote_ack + 1
	var end := mini(latest, start + SEND_WINDOW - 1)
	var b := StreamPeerBuffer.new()
	b.put_u8(PKT_INPUT)
	b.put_u32(start)
	var count := maxi(0, end - start + 1)
	b.put_u8(count)
	for f in range(start, start + count):
		b.put_u16(_local_inputs.get(f, 0))
	b.put_32(remote_contig)
	b.put_u32(frame)
	transport.send(b.data_array)


func _maybe_ping() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_ping_ms < PING_INTERVAL_MS:
		return
	_last_ping_ms = now
	var b := StreamPeerBuffer.new()
	b.put_u8(PKT_PING)
	b.put_u32(now & 0xFFFFFFFF)
	transport.send(b.data_array)


func _poll() -> void:
	for pkt in transport.poll():
		_handle_packet(pkt)


func _handle_packet(pkt: PackedByteArray) -> void:
	if pkt.is_empty():
		return
	_last_recv_ms = Time.get_ticks_msec()
	var b := StreamPeerBuffer.new()
	b.data_array = pkt
	var kind := b.get_u8()
	match kind:
		PKT_INPUT:
			if pkt.size() < 6:
				return
			var start := b.get_u32()
			var count := b.get_u8()
			if pkt.size() != 14 + count * 2:
				return
			for k in count:
				_receive_input(start + k, b.get_u16())
			var their_contig := b.get_32()
			remote_ack = maxi(remote_ack, their_contig)
			remote_frame = maxi(remote_frame, b.get_u32())
		PKT_CHECKSUM:
			if pkt.size() != 9:
				return
			var f := b.get_u32()
			_remote_cs[f] = b.get_u32()
			_compare_checksum(f)
		PKT_PING:
			if pkt.size() != 5:
				return
			var reply := StreamPeerBuffer.new()
			reply.put_u8(PKT_PONG)
			reply.put_u32(b.get_u32())
			transport.send(reply.data_array)
		PKT_PONG:
			if pkt.size() != 5:
				return
			var sent := b.get_u32()
			var now := Time.get_ticks_msec() & 0xFFFFFFFF
			if now >= sent:
				rtt_ms = int(now - sent)
		PKT_QUIT:
			remote_quit = true


func _receive_input(f: int, bits: int) -> void:
	if f <= remote_contig or _remote_inputs.has(f):
		return
	_remote_inputs[f] = bits
	if record_inputs:
		remote_log[f] = bits
	if f < frame:
		# Already simulated with a prediction: roll back if it was wrong.
		if _predicted.has(f) and _predicted[f] != bits:
			_rollback_to = f if _rollback_to < 0 else mini(_rollback_to, f)
		_predicted.erase(f)
	while _remote_inputs.has(remote_contig + 1):
		remote_contig += 1


# ----------------------------------------------------------------------------
# Desync detection
# ----------------------------------------------------------------------------

## A saved state for frame F is final once every input before F is confirmed.
func _update_checksums() -> void:
	while _next_cs_frame <= remote_contig + 1 and _next_cs_frame < frame:
		var f := _next_cs_frame
		if _states.has(f):
			var cs := DuelSim.checksum_of(_states[f])
			_local_cs[f] = cs
			var b := StreamPeerBuffer.new()
			b.put_u8(PKT_CHECKSUM)
			b.put_u32(f)
			b.put_u32(cs)
			transport.send(b.data_array)
			transport.send(b.data_array)   # sent twice: these are not repeated later
			_compare_checksum(f)
		_next_cs_frame += CHECKSUM_INTERVAL


func _compare_checksum(f: int) -> void:
	if _local_cs.has(f) and _remote_cs.has(f):
		if _local_cs[f] != _remote_cs[f]:
			if not desynced:
				desynced = true
				desync_frame = f
		else:
			checksums_matched += 1
		_local_cs.erase(f)
		_remote_cs.erase(f)


func _prune() -> void:
	var keep_from := mini(remote_contig, _next_cs_frame) - 4
	var keep_local := mini(remote_ack + 1, keep_from)
	for dict: Dictionary in [_states, _predicted, _remote_inputs]:
		for k: int in dict.keys():
			if k < keep_from:
				dict.erase(k)
	for k: int in _local_inputs.keys():
		if k < keep_local:
			_local_inputs.erase(k)
	for dict: Dictionary in [_local_cs, _remote_cs]:
		for k: int in dict.keys():
			if k < frame - 600:
				dict.erase(k)
