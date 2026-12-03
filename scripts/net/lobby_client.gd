class_name LobbyClient
extends Node
## TCP connection to the matchmaking server (newline-delimited JSON).
## Relay packets are queued per duel for RelayTransport; everything else is
## emitted through `message`.

signal connected
signal disconnected
signal message(msg: Dictionary)

const PROTOCOL := 2   # must match server/matchmaker.py
const MAX_BUFFER := 1 << 20

enum Status { IDLE, CONNECTING, OPEN, CLOSED }

var status: Status = Status.IDLE
var host := ""
var port := 0
var my_id := -1
var _tcp := StreamPeerTCP.new()
var _buf := PackedByteArray()
var _relay := {}    # duel id -> Array[PackedByteArray]


func connect_to(server_host: String, server_port: int) -> Error:
	close()
	host = server_host
	port = server_port
	var ip := server_host
	if not server_host.is_valid_ip_address():
		ip = IP.resolve_hostname(server_host, IP.TYPE_IPV4)
		if ip == "":
			return ERR_CANT_RESOLVE
	host = ip
	_tcp = StreamPeerTCP.new()
	var err := _tcp.connect_to_host(ip, server_port)
	if err == OK:
		status = Status.CONNECTING
	return err


func is_open() -> bool:
	return status == Status.OPEN


func close() -> void:
	if status == Status.OPEN or status == Status.CONNECTING:
		_tcp.disconnect_from_host()
	status = Status.IDLE
	_buf.clear()
	_relay.clear()
	my_id = -1


func send_msg(msg: Dictionary) -> void:
	if status != Status.OPEN:
		return
	_tcp.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())


## Relay packets received for a duel since the last call.
func take_relay(duel_id: String) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	if _relay.has(duel_id):
		for p: PackedByteArray in _relay[duel_id]:
			out.append(p)
		_relay.erase(duel_id)
	return out


func _process(_delta: float) -> void:
	poll()


func poll() -> void:
	if status != Status.CONNECTING and status != Status.OPEN:
		return
	_tcp.poll()
	var st := _tcp.get_status()
	match st:
		StreamPeerTCP.STATUS_CONNECTED:
			if status == Status.CONNECTING:
				status = Status.OPEN
				_tcp.set_no_delay(true)
				connected.emit()
			_read()
		StreamPeerTCP.STATUS_CONNECTING:
			pass
		_:
			var was_open := status == Status.OPEN or status == Status.CONNECTING
			status = Status.CLOSED
			if was_open:
				disconnected.emit()


func _read() -> void:
	var n := _tcp.get_available_bytes()
	if n <= 0:
		return
	var r: Array = _tcp.get_data(n)
	if r[0] != OK:
		return
	_buf.append_array(r[1])
	if _buf.size() > MAX_BUFFER:
		close()
		status = Status.CLOSED
		disconnected.emit()
		return
	while true:
		var idx := _buf.find(10)
		if idx < 0:
			break
		var line := _buf.slice(0, idx).get_string_from_utf8()
		_buf = _buf.slice(idx + 1)
		var parsed: Variant = JSON.parse_string(line)
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		var msg: Dictionary = parsed
		var kind := str(msg.get("t", ""))
		if kind == "relay":
			var duel := str(msg.get("duel", ""))
			if not _relay.has(duel):
				_relay[duel] = []
			_relay[duel].append(Marshalls.base64_to_raw(str(msg.get("d", ""))))
		else:
			if kind == "welcome":
				my_id = int(msg.get("id", -1))
			message.emit(msg)
