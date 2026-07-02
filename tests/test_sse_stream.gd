extends GutTest


## Integration tests for SSE streaming behavior that needs a live connection,
## using a local TCP server (the parser itself is unit-tested in
## test_sse_parsing.gd). Covers the failure paths through request(), which the
## pure parser tests can't reach.
class TestSSEStream extends GutTest:
	var _server: _TestServer

	func before_each() -> void:
		_server = _TestServer.new()

	func after_each() -> void:
		_server.stop()

	# A stream that sends a retry: hint and then stalls must surface that hint on
	# the timed-out Response — the idle timeout is how a severed long-lived stream
	# usually ends, and it's exactly when a reconnecting caller needs the backoff.
	func test_idle_timeout_preserves_parsed_retry() -> void:
		var preamble := "retry: 5000\n\n"
		# Chunked so the client stays in STATUS_BODY awaiting more chunks; the
		# preamble is ASCII, so its character count is its byte length.
		var chunk := "%x\r\n%s\r\n" % [preamble.length(), preamble]
		var port := _server.start((
			"HTTP/1.1 200 OK\r\n"
			+ "Content-Type: text/event-stream\r\n"
			+ "Transfer-Encoding: chunked\r\n\r\n"
			+ chunk
		), true)
		assert_ne(port, 0, "server failed to bind")

		var opts := C3Http.Options.new()
		opts.timeout = 0.5  # idle timeout: the server sends the retry block, then stalls
		opts.on_sse_event = func(_data: String, _event_type: String, _id: String) -> void:
			pass

		var res: C3Http.Response = await (
			C3Http
			._Impl
			.new()
			.request(
				"http://127.0.0.1:%d/" % port,
				PackedStringArray(),
				HTTPClient.METHOD_GET,
				"",
				opts
			)
		)

		assert_false(res.ok, "a stalled stream should time out")
		assert_eq(res.error.kind, C3Http.RequestError.Kind.TIMEOUT)
		assert_eq(res.sse_retry_ms, 5000, "the parsed retry: hint must survive the timeout")

	# A non-2xx response with on_sse_event set must fall back to ordinary body
	# collection instead of incremental SSE parsing, so the error body lands on
	# Response.body and the sink never fires.
	func test_non_2xx_body_is_collected_not_streamed() -> void:
		var body := "not found"
		var port := _server.start((
			"HTTP/1.1 404 Not Found\r\n"
			+ "Content-Type: text/plain\r\n"
			+ "Content-Length: %d\r\n\r\n%s" % [body.to_utf8_buffer().size(), body]
		))
		assert_ne(port, 0, "server failed to bind")

		var sink_calls := []
		var opts := C3Http.Options.new()
		opts.on_sse_event = func(data: String, event_type: String, id: String) -> void:
			sink_calls.append([data, event_type, id])

		var res: C3Http.Response = await (
			C3Http
			._Impl
			.new()
			.request(
				"http://127.0.0.1:%d/" % port,
				PackedStringArray(),
				HTTPClient.METHOD_GET,
				"",
				opts
			)
		)

		assert_false(res.ok, "a 404 status should not be ok")
		assert_eq(res.status, 404)
		assert_eq(res.body.get_string_from_utf8(), "not found")
		assert_eq(sink_calls.size(), 0, "the SSE sink must not fire for a non-2xx response")

	# Cancelling mid-stream (not pre-flight) must abort the live body-reading loop
	# with CANCELLED rather than waiting for the idle timeout — this is the actual
	# mechanism a caller uses to stop a long-lived SSE stream (see cancellation.md).
	func test_cancellation_mid_stream() -> void:
		var preamble := "data: hello\n\n"
		var chunk := "%x\r\n%s\r\n" % [preamble.length(), preamble]
		var port := _server.start((
			"HTTP/1.1 200 OK\r\n"
			+ "Content-Type: text/event-stream\r\n"
			+ "Transfer-Encoding: chunked\r\n\r\n"
			+ chunk
		), true)
		assert_ne(port, 0, "server failed to bind")

		var token := C3Http.CancellationToken.new()
		var opts := C3Http.Options.new()
		opts.timeout = 5.0  # long enough that cancellation, not the idle timeout, ends this
		opts.cancellation_token = token
		var event_count := [0]
		opts.on_sse_event = func(_data: String, _event_type: String, _id: String) -> void:
			event_count[0] += 1

		# Fires independently of the request's own polling loop, simulating a
		# caller cancelling from elsewhere while events are actively arriving.
		get_tree().create_timer(0.2).timeout.connect(func() -> void: token.cancel())

		var res: C3Http.Response = await (
			C3Http
			._Impl
			.new()
			.request(
				"http://127.0.0.1:%d/" % port,
				PackedStringArray(),
				HTTPClient.METHOD_GET,
				"",
				opts
			)
		)

		assert_false(res.ok, "a cancelled stream should not be ok")
		assert_eq(res.error.kind, C3Http.RequestError.Kind.CANCELLED)
		assert_eq(event_count[0], 1, "the preamble event should have already been delivered")


# Accepts one connection, sends the given raw HTTP response, then either holds
# the socket open and idle (stall=true, so the client hits its idle timeout
# rather than a clean stream close) or closes normally (stall=false).
class _TestServer:
	var port := 0
	var _server := TCPServer.new()
	var _thread := Thread.new()
	var _stop := false
	var _response := PackedByteArray()
	var _stall := false

	func start(response: String, stall: bool = false) -> int:
		for candidate: int in range(38900, 39000):
			if _server.listen(candidate, "127.0.0.1") == OK:
				port = candidate
				break
		if port == 0:
			return 0
		_response = response.to_utf8_buffer()
		_stall = stall
		_thread.start(_serve)
		return port

	func stop() -> void:
		_stop = true
		if _thread.is_started():
			_thread.wait_to_finish()
		_server.stop()

	func _serve() -> void:
		var peer := _wait_for_connection()
		if peer == null:
			return
		_drain_request(peer)
		peer.put_data(_response)
		if _stall:
			var deadline := Time.get_ticks_msec() + 5000
			while not _stop and Time.get_ticks_msec() < deadline:
				peer.poll()
				if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
					break
				OS.delay_msec(10)
		peer.disconnect_from_host()

	func _wait_for_connection() -> StreamPeerTCP:
		var deadline := Time.get_ticks_msec() + 3000
		while not _stop and Time.get_ticks_msec() < deadline:
			if _server.is_connection_available():
				return _server.take_connection()
			OS.delay_msec(5)
		return null

	func _drain_request(peer: StreamPeerTCP) -> void:
		var raw := ""
		var deadline := Time.get_ticks_msec() + 2000
		while Time.get_ticks_msec() < deadline and not _stop:
			peer.poll()
			var n := peer.get_available_bytes()
			if n > 0:
				var r: Array = peer.get_data(n)
				raw += (r[1] as PackedByteArray).get_string_from_utf8()
				if "\r\n\r\n" in raw:
					return
			OS.delay_msec(5)
