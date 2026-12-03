class_name DirectLink
extends RefCounted
## Direct-IP handshake over UDP (no server).
##
## Host: binds a port and waits for "KDHELLO|<protocol>", answers
##       "KDWELCOME|<protocol>|<first_to>|<tempo>". The host is player 1 (side 0)
##       and its match settings are used.
## Join: sends HELLO to ip:port every 200 ms until WELCOME arrives.
## The host must be reachable: same LAN, or a forwarded UDP port.

const JOIN_TIMEOUT_MS := 10000
const HELLO_INTERVAL_MS := 200

var socket := PacketPeerUDP.new()
var is_host := false
var first_to := 3
var tempo := DuelSim.DEFAULT_TEMPO
var host_ip := ""
var host_port := 0
var peer_ip := ""
var peer_port := 0
var done := false
var failed := ""

var _start_ms := 0
var _last_send_ms := 0


func host(port: int, first_to_rounds: int, tempo_pct: int) -> Error:
	is_host = true
	first_to = first_to_rounds
	tempo = tempo_pct
	_start_ms = Time.get_ticks_msec()
	return socket.bind(port)


func join(address: String, port: int) -> Error:
	is_host = false
	var ip := address
	if not address.is_valid_ip_address():
		ip = IP.resolve_hostname(address, IP.TYPE_IPV4)
		if ip == "":
			failed = "Could not resolve " + address
			return ERR_CANT_RESOLVE
	host_ip = ip
	host_port = port
	_start_ms = Time.get_ticks_msec()
	for _attempt in 20:
		if socket.bind(randi_range(20000, 60000)) == OK:
			return OK
	failed = "Could not open a UDP port"
	return ERR_CANT_OPEN


func _hello() -> String:
	return "KDHELLO|%d" % RollbackSession.PROTOCOL


func _welcome() -> String:
	return "KDWELCOME|%d|%d|%d" % [RollbackSession.PROTOCOL, first_to, tempo]


func poll() -> void:
	if done or failed != "":
		return
	var now := Time.get_ticks_msec()
	if not is_host:
		if now - _start_ms > JOIN_TIMEOUT_MS:
			failed = "No answer from %s:%d" % [host_ip, host_port]
			return
		if now - _last_send_ms >= HELLO_INTERVAL_MS:
			_last_send_ms = now
			socket.set_dest_address(host_ip, host_port)
			socket.put_packet(_hello().to_ascii_buffer())
	while socket.get_available_packet_count() > 0:
		var pkt := socket.get_packet()
		var ip := socket.get_packet_ip()
		var port := socket.get_packet_port()
		var parts := pkt.get_string_from_ascii().split("|")
		if is_host and parts.size() == 2 and parts[0] == "KDHELLO":
			socket.set_dest_address(ip, port)
			if int(parts[1]) != RollbackSession.PROTOCOL:
				socket.put_packet("KDBADVER".to_ascii_buffer())
				continue
			socket.put_packet(_welcome().to_ascii_buffer())
			peer_ip = ip
			peer_port = port
			done = true
			return
		if not is_host and parts.size() >= 1 and parts[0] == "KDBADVER":
			failed = "The host is running a different game version"
			return
		if not is_host and parts.size() == 4 and parts[0] == "KDWELCOME" and ip == host_ip:
			if int(parts[1]) != RollbackSession.PROTOCOL:
				failed = "The host is running a different game version"
				return
			first_to = clampi(int(parts[2]), 1, DuelSim.MAX_FIRST_TO)
			tempo = clampi(int(parts[3]), DuelSim.MIN_TEMPO, DuelSim.MAX_TEMPO)
			peer_ip = ip
			peer_port = port
			done = true
			return


func make_transport() -> UdpTransport:
	var t := UdpTransport.new(socket, peer_ip, peer_port)
	t.label = "direct IP"
	if is_host:
		# The joiner keeps saying hello until a welcome gets through.
		t.auto_replies[_hello()] = _welcome().to_ascii_buffer()
	return t


func close() -> void:
	socket.close()
