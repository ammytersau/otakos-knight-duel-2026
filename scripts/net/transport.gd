class_name NetTransport
extends RefCounted
## Unreliable, unordered datagram link to the other player.
## The rollback protocol tolerates loss and reordering, so any of these work.


func send(_data: PackedByteArray) -> void:
	pass


func poll() -> Array[PackedByteArray]:
	return []


func close() -> void:
	pass


## Short label for the HUD ("direct", "relay", ...).
func describe() -> String:
	return ""
