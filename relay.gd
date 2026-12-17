extends SceneTree
## Draftborn relay server: pairs two players by a 4-character room code and passes their game
## messages back and forth over WebSockets. No game logic here: both games simulate the battles.
##
## Control messages (text, JSON):
##   client -> server  {"t":"host"}                -> {"t":"room","code":"K7Q2"}
##   client -> server  {"t":"join","code":"K7Q2"}  -> both get {"t":"paired","role":"host"|"guest"}
##                                                  or {"t":"error","reason":"no_room"|"room_full"}
##   client -> server  {"t":"ping"}                 (keep-alive, ignored)
##   server -> client  {"t":"peer_left"}            the other player disconnected
## Game messages (binary) are forwarded untouched to the paired player.
##
## Run: godot --headless --path . --script res://relay.gd   (port from $PORT, default 8080)

const CODE_ALPHA := "0123456789ABCDEFGHJKLMNPQRSTUVWXYZ"
const ROOM_TTL := 30.0 * 60.0  # an unjoined room is dropped after 30 minutes

var server := TCPServer.new()
var pending: Array = []      # [{tcp, ws, t}] still doing the WebSocket handshake
var clients: Array = []      # [{ws, room, partner}]
var rooms: Dictionary = {}   # code -> {host, guest, t}
var rng := RandomNumberGenerator.new()
var clock := 0.0


func _init() -> void:
	rng.randomize()
	var port := int(OS.get_environment("PORT")) if OS.get_environment("PORT") != "" else 8080
	var err := server.listen(port, "*")
	print("RELAY listening on port %d (err %d)" % [port, err])
	if err != OK:
		quit(1)


func _process(delta: float) -> bool:
	clock += delta
	_accept()
	_handshakes()
	_pump()
	_expire_rooms()
	return false


func _accept() -> void:
	while server.is_connection_available():
		var tcp := server.take_connection()
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = 1 << 20
		ws.outbound_buffer_size = 1 << 20
		ws.max_queued_packets = 4096
		if ws.accept_stream(tcp) == OK:
			pending.append({"ws": ws, "t": clock})


func _handshakes() -> void:
	var keep: Array = []
	for p in pending:
		var ws: WebSocketPeer = p.ws
		ws.poll()
		match ws.get_ready_state():
			WebSocketPeer.STATE_OPEN:
				clients.append({"ws": ws, "room": "", "partner": null})
			WebSocketPeer.STATE_CONNECTING:
				if clock - float(p.t) < 10.0:
					keep.append(p)
	pending = keep


func _pump() -> void:
	var gone: Array = []
	for c in clients:
		var ws: WebSocketPeer = c.ws
		ws.poll()
		if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			gone.append(c)
			continue
		while ws.get_available_packet_count() > 0:
			var data := ws.get_packet()
			if ws.was_string_packet():
				_control(c, data.get_string_from_utf8())
			elif c.partner != null:
				(c.partner.ws as WebSocketPeer).send(data, WebSocketPeer.WRITE_MODE_BINARY)
	for c in gone:
		_drop(c)


func _control(c: Dictionary, text: String) -> void:
	var m = JSON.parse_string(text)
	if typeof(m) != TYPE_DICTIONARY:
		return
	match String(m.get("t", "")):
		"host":
			var code := _new_code()
			rooms[code] = {"host": c, "guest": null, "t": clock}
			c.room = code
			_send(c, {"t": "room", "code": code})
		"join":
			var code := String(m.get("code", "")).strip_edges().to_upper().replace("O", "0").replace("I", "1")
			var r = rooms.get(code)
			if r == null:
				_send(c, {"t": "error", "reason": "no_room"})
			elif r.guest != null:
				_send(c, {"t": "error", "reason": "room_full"})
			else:
				r.guest = c
				c.room = code
				c.partner = r.host
				r.host.partner = c
				_send(r.host, {"t": "paired", "role": "host"})
				_send(c, {"t": "paired", "role": "guest"})


func _send(c: Dictionary, m: Dictionary) -> void:
	(c.ws as WebSocketPeer).send_text(JSON.stringify(m))


func _new_code() -> String:
	while true:
		var s := ""
		for i in 4:
			s += CODE_ALPHA[rng.randi() % CODE_ALPHA.length()]
		if not rooms.has(s):
			return s
	return ""


func _drop(c: Dictionary) -> void:
	clients.erase(c)
	if c.partner != null:
		var p: Dictionary = c.partner
		p.partner = null
		if (p.ws as WebSocketPeer).get_ready_state() == WebSocketPeer.STATE_OPEN:
			_send(p, {"t": "peer_left"})
	if c.room != "" and rooms.has(c.room):
		rooms.erase(c.room)


func _expire_rooms() -> void:
	for code in rooms.keys():
		var r: Dictionary = rooms[code]
		if r.guest == null and clock - float(r.t) > ROOM_TTL:
			rooms.erase(code)
