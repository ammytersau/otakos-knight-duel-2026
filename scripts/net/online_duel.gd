class_name OnlineDuel
extends RefCounted
## Sets up the link for one online duel, lobby or direct IP, and hands back a
## transport. Lobby duels try UDP hole punching first and fall back to the
## server relay; the relay can also take over mid-match if only one side's
## punch got through. Poll it every frame until `ready` (or `failed`).

enum Kind { LOBBY, DIRECT_HOST, DIRECT_JOIN }

var kind: Kind = Kind.LOBBY
var side := 0
var first_to := 3
var tempo := DuelSim.DEFAULT_TEMPO
var opponent_name := "Rival"
var duel_id := ""
var lobby: LobbyClient
var force_relay := false

var transport: NetTransport
var ready := false
var failed := ""
var status := ""

var _puncher: HolePuncher
var _link: DirectLink
var _relay_requested := false
var _relay_on := false


## Lobby duel. `msg` is the server's "duel_start" message.
func start_lobby(client: LobbyClient, msg: Dictionary, relay_only: bool = false) -> void:
	kind = Kind.LOBBY
	lobby = client
	force_relay = relay_only
	duel_id = str(msg.get("duel", ""))
	side = clampi(int(msg.get("side", 0)), 0, 1)
	first_to = clampi(int(msg.get("first_to", 3)), 1, DuelSim.MAX_FIRST_TO)
	tempo = clampi(int(msg.get("tempo", DuelSim.DEFAULT_TEMPO)), DuelSim.MIN_TEMPO, DuelSim.MAX_TEMPO)
	opponent_name = str(msg.get("opponent", "Rival"))
	if force_relay:
		_request_relay()
		return
	status = "Connecting to %s..." % opponent_name
	_puncher = HolePuncher.new()
	if not _puncher.start(lobby.host, int(msg.get("udp_port", 0)), str(msg.get("token", "")), duel_id):
		_request_relay()


func start_direct_host(port: int, first_to_rounds: int, tempo_pct: int) -> void:
	kind = Kind.DIRECT_HOST
	side = 0
	first_to = first_to_rounds
	tempo = tempo_pct
	opponent_name = "Guest"
	_link = DirectLink.new()
	var err := _link.host(port, first_to_rounds, tempo_pct)
	if err != OK:
		failed = "Could not open UDP port %d (%s)" % [port, error_string(err)]
		return
	status = "Hosting on UDP port %d. Waiting for the other player..." % port


func start_direct_join(address: String, port: int) -> void:
	kind = Kind.DIRECT_JOIN
	side = 1
	opponent_name = "Host"
	_link = DirectLink.new()
	if _link.join(address, port) != OK:
		failed = _link.failed
		return
	status = "Contacting %s:%d..." % [address, port]


## Feed lobby messages for this duel (peer_endpoints, relay_on).
func on_lobby_message(msg: Dictionary) -> void:
	if str(msg.get("duel", "")) != duel_id:
		return
	match str(msg.get("t", "")):
		"peer_endpoints":
			if _puncher != null and not _relay_on:
				var pub: Variant = msg.get("public", [])
				var lan: Variant = msg.get("local", [])
				_puncher.set_peer(pub if pub is Array else [], lan if lan is Array else [])
		"relay_on":
			_relay_on = true
			if transport != null:
				transport.close()   # a punched link that only worked one way
			elif _puncher != null:
				_puncher.close()
			transport = RelayTransport.new(lobby, duel_id)
			ready = true
			status = ""


func poll() -> void:
	if failed != "":
		return
	match kind:
		Kind.LOBBY:
			if _relay_on:
				return
			if _puncher != null and not ready:
				_puncher.poll()
				if _puncher.succeeded:
					transport = _puncher.make_transport()
					ready = true
					status = ""
				elif _puncher.failed:
					_request_relay()
			if lobby != null and not lobby.is_open():
				failed = "Lost connection to the matchmaking server"
		_:
			if _link != null and not ready:
				_link.poll()
				if _link.failed != "":
					failed = _link.failed
				elif _link.done:
					first_to = _link.first_to
					tempo = _link.tempo
					transport = _link.make_transport()
					ready = true
					status = ""


func _request_relay() -> void:
	if _relay_requested:
		return
	_relay_requested = true
	status = "Direct connection failed, switching to the server relay..."
	lobby.send_msg({"t": "relay_request", "duel": duel_id})


## Leave the duel: tell the server (lobby duels) and close sockets.
func close() -> void:
	if kind == Kind.LOBBY and lobby != null and duel_id != "":
		lobby.send_msg({"t": "duel_end", "duel": duel_id})
	if _puncher != null and not (transport is UdpTransport):
		_puncher.close()
	if transport != null:
		transport.close()
	elif _link != null:
		_link.close()
