extends GutTest


# Accepts one connection, drains the request, sends a canned raw response (or
# nothing at all when empty), then closes. Sending immediately-on-connect can be
# requested for protocol-level failures (e.g. plaintext bytes to a TLS client).
class _OneShotServer:
	var port := 0
	var _server := TCPServer.new()
	var _thread := Thread.new()
	var _stop := false

	# Starts listening on a free loopback port and returns it, or 0 on failure.
	func start(response: String, send_on_connect := false) -> int:
		for candidate: int in range(39300, 39400):
			if _server.listen(candidate, "127.0.0.1") == OK:
				port = candidate
				break
		if port == 0:
			return 0
		_thread.start(func() -> void: _serve(response, send_on_connect))
		return port

	func stop() -> void:
		_stop = true
		if _thread.is_started():
			_thread.wait_to_finish()
		_server.stop()

	func _serve(response: String, send_on_connect: bool) -> void:
		var peer := _wait_for_connection()
		if peer == null:
			return
		if not send_on_connect:
			_drain_request(peer)
		if not response.is_empty():
			peer.put_data(response.to_utf8_buffer())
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


## Unit tests for the connect-phase [enum HTTPClient.Status] →
## [enum HTTPRequest.Result] mapping ([method _Impl._result_from_status]).
class TestResultFromStatus extends GutTest:
	var impl: C3Http._Impl

	func before_each() -> void:
		impl = C3Http._Impl.new()

	func test_cant_resolve() -> void:
		assert_eq(
			impl._result_from_status(HTTPClient.STATUS_CANT_RESOLVE),
			HTTPRequest.RESULT_CANT_RESOLVE
		)

	func test_cant_connect() -> void:
		assert_eq(
			impl._result_from_status(HTTPClient.STATUS_CANT_CONNECT),
			HTTPRequest.RESULT_CANT_CONNECT
		)

	func test_tls_handshake_error() -> void:
		assert_eq(
			impl._result_from_status(HTTPClient.STATUS_TLS_HANDSHAKE_ERROR),
			HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR
		)

	func test_connection_error() -> void:
		assert_eq(
			impl._result_from_status(HTTPClient.STATUS_CONNECTION_ERROR),
			HTTPRequest.RESULT_CONNECTION_ERROR
		)

	func test_unexpected_status_falls_back_to_cant_connect() -> void:
		assert_eq(
			impl._result_from_status(HTTPClient.STATUS_DISCONNECTED),
			HTTPRequest.RESULT_CANT_CONNECT
		)


## Integration tests asserting that real failures carry the equivalent
## [enum HTTPRequest.Result] code on [member C3Http.RequestError.result].
## Each test runs a real HTTPClient against a loopback server (or a guaranteed
## failure target such as an RFC 6761 .invalid hostname). There is no live
## RESULT_CANT_CONNECT test: on Windows, HTTPClient never leaves
## STATUS_CONNECTING for a refused loopback connect, so the mapping is covered
## only by the TestResultFromStatus unit tests above.
class TestLiveResultCodes extends GutTest:
	var _server: _OneShotServer

	func before_each() -> void:
		_server = _OneShotServer.new()

	func after_each() -> void:
		_server.stop()

	func _request(url: String, opts: C3Http.Options = null) -> C3Http.Response:
		if opts == null:
			opts = C3Http.Options.new()
		if opts.timeout == 0.0:
			opts.timeout = 5.0
		var res: C3Http.Response = await C3Http._Impl.new().request(
			url, PackedStringArray(), HTTPClient.METHOD_GET, "", opts
		)
		return res

	func test_non_2xx_result_is_success() -> void:
		# Native HTTPRequest reports a non-2xx response as RESULT_SUCCESS with the
		# status in response_code — the error result must match for parity.
		var port := _server.start(
			"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
		)
		assert_ne(port, 0, "server failed to bind a port")
		var res := await _request("http://127.0.0.1:%d/" % port)
		assert_false(res.ok)
		assert_eq(res.error.kind, C3Http.RequestError.Kind.HTTP)
		assert_eq(res.error.result, HTTPRequest.RESULT_SUCCESS)
		assert_eq(res.error.status, 404)

	func test_server_closing_without_response_is_no_response() -> void:
		var port := _server.start("")
		assert_ne(port, 0, "server failed to bind a port")
		var res := await _request("http://127.0.0.1:%d/" % port)
		assert_false(res.ok)
		assert_eq(res.error.kind, C3Http.RequestError.Kind.TRANSPORT)
		assert_eq(res.error.result, HTTPRequest.RESULT_NO_RESPONSE)

	func test_unresolvable_host_is_cant_resolve() -> void:
		# RFC 6761 reserves .invalid: resolution is guaranteed to fail.
		var res := await _request("http://c3http-test.invalid/")
		assert_false(res.ok)
		assert_eq(res.error.kind, C3Http.RequestError.Kind.TRANSPORT)
		assert_eq(res.error.result, HTTPRequest.RESULT_CANT_RESOLVE)

	func test_plaintext_server_over_https_is_tls_handshake_error() -> void:
		# The server answers the TLS ClientHello with plaintext HTTP, which is not
		# a valid TLS record, so the handshake fails.
		var port := _server.start(
			"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
			true
		)
		assert_ne(port, 0, "server failed to bind a port")
		var res := await _request("https://127.0.0.1:%d/" % port)
		assert_false(res.ok)
		assert_eq(res.error.kind, C3Http.RequestError.Kind.TRANSPORT)
		assert_eq(res.error.result, HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR)
		# The failed handshake logs an engine error; assert it so GUT treats the
		# expected log as handled rather than an unexpected failure.
		assert_engine_error("TLS handshake error")

	func test_unopenable_download_file_is_download_file_cant_open() -> void:
		var port := _server.start(
			"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
		)
		assert_ne(port, 0, "server failed to bind a port")
		var opts := C3Http.Options.new()
		# The parent directory does not exist, so the open fails.
		opts.download_file = "user://c3http_no_such_dir/download.bin"
		var res := await _request("http://127.0.0.1:%d/" % port, opts)
		assert_false(res.ok)
		assert_eq(res.error.kind, C3Http.RequestError.Kind.CLIENT)
		assert_eq(
			res.error.result, HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN
		)
