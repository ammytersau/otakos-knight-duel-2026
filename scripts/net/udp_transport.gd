class_name UdpTransport
extends NetTransport
## Plain UDP to one peer endpoint (after hole punching or a direct-IP handshake).

## Control packets (text starting with 'K') are not game data. Any whose text
## starts with one of these prefixes is answered with the mapped reply, so a
## peer still finishing its handshake or hole punch gets its answer.
var auto_replies := {}
var socket: PacketPeerUDP
var peer_ip := ""
var peer_port := 0
var label := "direct"


func _init(sock: PacketPeerUDP, ip: String, port: int) -> void:
	socket = sock
	peer_ip = ip
	peer_port = port


func send(data: PackedByteArray) -> void:
	socket.set_dest_address(peer_ip, peer_port)
	socket.put_packet(data)


func poll() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	while socket.get_available_packet_count() > 0:
		var pkt := socket.get_packet()
		var ip := socket.get_packet_ip()
		var port := socket.get_packet_port()
		if pkt.is_empty():
			continue
		if pkt[0] == 75:   # 'K': control packet
			var text := pkt.get_string_from_ascii()
			for prefix: String in auto_replies:
				if text.begins_with(prefix):
					socket.set_dest_address(ip, port)
					socket.put_packet(auto_replies[prefix])
			continue
		if ip == peer_ip and port == peer_port:
			out.append(pkt)
	return out


func close() -> void:
	socket.close()


func describe() -> String:
	return label
