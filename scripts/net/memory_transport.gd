class_name MemoryTransport
extends NetTransport
## In-process link for tests: simulated latency, jitter and packet loss.
## Time is a frame counter advanced by the test (`now`), so runs are repeatable.

var other: MemoryTransport
var latency := 0
var jitter := 0
var loss_pct := 0
var now := 0
var rng := RandomNumberGenerator.new()
var _inbox: Array = []   # [deliver_at, data]


static func make_pair(lat: int, jit: int, loss: int, seed_value: int) -> Array[MemoryTransport]:
	var a := MemoryTransport.new()
	var b := MemoryTransport.new()
	a.other = b
	b.other = a
	for t in [a, b]:
		t.latency = lat
		t.jitter = jit
		t.loss_pct = loss
	a.rng.seed = seed_value
	b.rng.seed = seed_value + 1
	var pair: Array[MemoryTransport] = [a, b]
	return pair


func send(data: PackedByteArray) -> void:
	if rng.randi_range(0, 99) < loss_pct:
		return
	other._inbox.append([now + latency + rng.randi_range(0, jitter), data.duplicate()])


func poll() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var keep: Array = []
	for item in _inbox:
		if item[0] <= now:
			out.append(item[1])
		else:
			keep.append(item)
	_inbox = keep
	return out


func describe() -> String:
	return "memory"
