class_name RelayTransport
extends NetTransport
## Fallback when hole punching fails: packets go through the matchmaking
## server over the lobby's TCP connection. Adds latency, but always connects.

var lobby: LobbyClient
var duel_id := ""


func _init(lobby_client: LobbyClient, duel: String) -> void:
	lobby = lobby_client
	duel_id = duel


func send(data: PackedByteArray) -> void:
	lobby.send_msg({"t": "relay", "duel": duel_id, "d": Marshalls.raw_to_base64(data)})


func poll() -> Array[PackedByteArray]:
	return lobby.take_relay(duel_id)


func describe() -> String:
	return "relay"
