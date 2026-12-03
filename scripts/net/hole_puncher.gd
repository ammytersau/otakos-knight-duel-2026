class_name HolePuncher
extends RefCounted
## UDP hole punching for a lobby duel.
##
## 1. Bind a UDP socket and send "KDREG|token|lan_ip|lan_port" to the server's
##    UDP port. The server sees our public address and, once both players have
##    registered, sends each the other's public and LAN endpoints over TCP.
## 2. Send "KDPUNCH|duel" to the peer's endpoints. Outgoing packets open our
##    NAT for the peer's replies. Answer any PUNCH with "KDACK|duel".
## 3. The first ACK received fixes the peer endpoint: success.
## If nothing gets through in time, the caller falls back to the server relay.

const REGISTER_INTERVAL_MS := 200
const PUNCH_INTERVAL_MS := 100
const TIMEOUT_MS := 6000

var socket := PacketPeerUDP.new()
var server_ip := ""
var server_udp_port := 0
var token := ""
var duel_id := ""

var succeeded := false
var failed := false
var peer_ip := ""
var peer_port := 0

var _candidates: Array = []   # [ip, port]
var _have_peer := false
var _start_ms := 0
var _last_send_ms := 0


func start(server_ip_: String, server_udp_port_: int, token_: String, duel: String) -> bool:
	server_ip = server_ip_
	server_udp_port = server_udp_port_
	token = token_
	duel_id = duel
	_start_ms = Time.get_ticks_msec()
	for _attempt in 20:
		if socket.bind(randi_range(20000, 60000)) == OK:
			return true
	failed = true
	return false


## Called when the server sends "peer_endpoints".
func set_peer(public_ep: Array, local_ep: Array) -> void:
	_candidates.clear()
	for ep in [public_ep, local_ep]:
		if ep is Array and ep.size() == 2 and str(ep[0]) != "" and int(ep[1]) > 0:
			var c := [str(ep[0]), int(ep[1])]
			if not _candidates.has(c):
				_candidates.append(c)
	_have_peer = true


func poll() -> void:
	if succeeded or failed:
		return
	var now := Time.get_ticks_msec()
	if now - _start_ms > TIMEOUT_MS:
		failed = true
		return
	if not _have_peer:
		if now - _last_send_ms >= REGISTER_INTERVAL_MS:
			_last_send_ms = now
			_send(server_ip, server_udp_port, "KDREG|%s|%s|%d" % [token, lan_ip(), socket.get_local_port()])
	elif now - _last_send_ms >= PUNCH_INTERVAL_MS:
		_last_send_ms = now
		for c in _candidates:
			_send(c[0], c[1], "KDPUNCH|" + duel_id)

	while socket.get_available_packet_count() > 0:
		var pkt := socket.get_packet()
		var ip := socket.get_packet_ip()
		var port := socket.get_packet_port()
		var text := pkt.get_string_from_ascii()
		if text == "KDPUNCH|" + duel_id:
			_send(ip, port, "KDACK|" + duel_id)
		elif text == "KDACK|" + duel_id:
			peer_ip = ip
			peer_port = port
			succeeded = true
			return


## Socket + reply rule for the game traffic once punching succeeded.
func make_transport() -> UdpTransport:
	var t := UdpTransport.new(socket, peer_ip, peer_port)
	t.label = "direct (punched)"
	t.auto_replies["KDPUNCH|" + duel_id] = ("KDACK|" + duel_id).to_ascii_buffer()
	return t


func close() -> void:
	socket.close()


func _send(ip: String, port: int, text: String) -> void:
	socket.set_dest_address(ip, port)
	socket.put_packet(text.to_ascii_buffer())


## This machine's private LAN IPv4 address ("" if none), so two players behind
## the same router can reach each other directly.
static func lan_ip() -> String:
	for a in IP.get_local_addresses():
		if a.begins_with("192.168.") or a.begins_with("10."):
			return a
		if a.begins_with("172."):
			var parts := a.split(".")
			if parts.size() == 4 and int(parts[1]) >= 16 and int(parts[1]) <= 31:
				return a
	return ""
