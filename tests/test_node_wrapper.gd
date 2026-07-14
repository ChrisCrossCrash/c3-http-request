extends GutTest


# Test impl that stays in flight until released, so tests can observe the
# node's busy state, cancel mid-request, or free the node mid-request. Polls
# the cancellation token each frame like the real impl.
class HangingImpl extends C3Http._Impl:
	var released := false
	var response: C3Http.Response = null
	var last_options: C3Http.Options = null

	func request(
		_url: String,
		_custom_headers: PackedStringArray,
		_method: int,
		_request_data: Variant,
		options: C3Http.Options,
		_redirects_left: int = -1,
		_on_worker: bool = false,
		_start_ms: int = -1,
		_force_fresh: bool = false
	) -> C3Http.Response:
		last_options = options
		var tree := Engine.get_main_loop() as SceneTree
		while not released:
			var token := options.cancellation_token
			if token != null and token.is_cancelled():
				return _fail(
					C3Http.RequestError.cancelled("Request was cancelled.")
				)
			await tree.process_frame
		return response if response != null else C3Http.Response.new()


# Test impl that invokes the Options callback sinks with scripted values
# before resolving, so tests can observe the node's internal wiring.
class CallbackImpl extends C3Http._Impl:
	var progress_calls: Array = []
	var status_calls: Array = []
	var response: C3Http.Response = null
	# Frames to stay in flight after firing the callbacks, so tests can
	# observe mid-flight state through the node's polling getters.
	var hold_frames := 0

	func request(
		_url: String,
		_custom_headers: PackedStringArray,
		_method: int,
		_request_data: Variant,
		options: C3Http.Options,
		_redirects_left: int = -1,
		_on_worker: bool = false,
		_start_ms: int = -1,
		_force_fresh: bool = false
	) -> C3Http.Response:
		var tree := Engine.get_main_loop() as SceneTree
		await tree.process_frame
		for args: Array in status_calls:
			_emit(options.on_status_changed, false, args)
		for args: Array in progress_calls:
			_emit(options.on_progress, false, args)
		for _i: int in hold_frames:
			await tree.process_frame
		return response if response != null else C3Http.Response.new()


## The node's public surface must mirror the native HTTPRequest node exactly.
class TestParitySurface extends GutTest:
	var node: C3HTTPRequest

	func before_each() -> void:
		node = autofree(C3HTTPRequest.new())

	func test_is_node() -> void:
		assert_is(node, Node)

	func test_has_request_completed_signal() -> void:
		assert_true(node.has_signal("request_completed"))

	func test_request_completed_is_the_only_signal() -> void:
		var script: Script = node.get_script()
		var signals := script.get_script_signal_list()
		assert_eq(signals.size(), 1)
		assert_eq(signals[0]["name"], "request_completed")

	func test_default_accept_gzip() -> void:
		assert_true(node.accept_gzip)

	func test_default_body_size_limit() -> void:
		assert_eq(node.body_size_limit, -1)

	func test_default_download_chunk_size() -> void:
		assert_eq(node.download_chunk_size, 65536)

	func test_default_download_file() -> void:
		assert_eq(node.download_file, "")

	func test_default_max_redirects() -> void:
		assert_eq(node.max_redirects, 8)

	func test_default_timeout() -> void:
		assert_eq(node.timeout, 0.0)

	func test_default_use_threads() -> void:
		assert_false(node.use_threads)

	func test_has_parity_methods() -> void:
		for m: String in [
			"request",
			"request_raw",
			"cancel_request",
			"get_http_client_status",
			"get_body_size",
			"get_downloaded_bytes",
			"set_tls_options",
			"set_http_proxy",
			"set_https_proxy",
		]:
			assert_true(node.has_method(m), "missing method %s" % m)

	func test_idle_status_is_disconnected() -> void:
		assert_eq(
			node.get_http_client_status(), HTTPClient.STATUS_DISCONNECTED
		)

	func test_idle_downloaded_bytes_is_zero() -> void:
		assert_eq(node.get_downloaded_bytes(), 0)

	func test_idle_body_size_is_unknown() -> void:
		assert_eq(node.get_body_size(), -1)


## request()/request_raw() validate synchronously and return an Error code,
## exactly like the native node; the outcome arrives later via the signal.
class TestSynchronousErrors extends GutTest:
	var mock: C3Http.Mock

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()

	func after_each() -> void:
		mock.uninstall()

	func test_not_in_tree_is_err_unconfigured() -> void:
		var node: C3HTTPRequest = autofree(C3HTTPRequest.new())
		assert_eq(node.request("https://example.com"), ERR_UNCONFIGURED)

	func test_in_tree_is_ok() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		assert_eq(node.request("https://example.com"), OK)

	func test_missing_scheme_is_err_invalid_parameter() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		assert_eq(node.request("example.com"), ERR_INVALID_PARAMETER)

	func test_unsupported_scheme_is_err_invalid_parameter() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		assert_eq(node.request("ftp://example.com"), ERR_INVALID_PARAMETER)

	func test_request_raw_validates_like_request() -> void:
		var node: C3HTTPRequest = autofree(C3HTTPRequest.new())
		assert_eq(node.request_raw("https://example.com"), ERR_UNCONFIGURED)

	func test_second_request_while_in_flight_is_err_busy() -> void:
		var hanging := HangingImpl.new()
		C3Http._impl = hanging
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		assert_eq(node.request("https://example.com"), OK)
		assert_eq(node.request("https://example.com"), ERR_BUSY)
		hanging.released = true

	func test_new_request_after_completion_is_ok() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		assert_eq(node.request("https://example.com"), OK)
		await wait_for_signal(node.request_completed, 2)
		assert_eq(node.request("https://example.com"), OK)


## The degenerate inputs the native node rejects synchronously are rejected
## the same way: a too-short host returns ERR_CANT_CONNECT while still
## emitting the deferred RESULT_CANT_CONNECT signal, and server-mode or null
## TLS options are refused by the setter.
class TestNativeSyncFailureParity extends GutTest:
	var mock: C3Http.Mock
	var node: C3HTTPRequest

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()
		node = add_child_autofree(C3HTTPRequest.new())
		watch_signals(node)

	func after_each() -> void:
		mock.uninstall()

	func test_short_host_returns_err_cant_connect() -> void:
		assert_eq(node.request("http://ab/"), ERR_CANT_CONNECT)
		assert_eq(mock.call_count, 0, "the client must never be reached")
		assert_push_error("too short")

	func test_short_host_still_emits_cant_connect_deferred() -> void:
		# Native both returns ERR_CANT_CONNECT and defer-emits the signal.
		node.request("http://ab/")
		assert_signal_not_emitted(node, "request_completed")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[
				HTTPRequest.RESULT_CANT_CONNECT,
				0,
				PackedStringArray(),
				PackedByteArray(),
			]
		)
		assert_push_error("too short")

	func test_busy_until_deferred_failure_emits() -> void:
		# Native sets requesting before validating the connection start, so
		# the node stays busy until the deferred failure resolves.
		node.request("http://ab/")
		assert_eq(node.request("https://example.com"), ERR_BUSY)
		await wait_for_signal(node.request_completed, 2)
		assert_eq(node.request("https://example.com"), OK)
		assert_push_error("too short")

	func test_cancel_suppresses_deferred_failure() -> void:
		node.request("http://ab/")
		node.cancel_request()
		await wait_process_frames(3)
		assert_signal_not_emitted(node, "request_completed")
		assert_push_error("too short")

	func test_unparsable_url_is_err_invalid_parameter() -> void:
		# Bad bracket syntax parses to null; native rejects unparsable URLs
		# synchronously.
		assert_eq(node.request("http://[::1/"), ERR_INVALID_PARAMETER)
		assert_eq(mock.call_count, 0)

	func test_ipv6_literal_host_is_not_rejected() -> void:
		# "[::1]" strips to the 3-character host "::1"; it must not be
		# mistaken for a too-short hostname.
		assert_eq(node.request("http://[::1]:39999/"), OK)
		await wait_for_signal(node.request_completed, 2)
		assert_eq(mock.call_count, 1)

	func test_server_tls_options_rejected() -> void:
		node.set_tls_options(
			TLSOptions.server(CryptoKey.new(), X509Certificate.new())
		)
		assert_push_error("client TLS options")
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_null(mock.last_call["options"].tls_options)

	func test_null_tls_options_rejected() -> void:
		var tls := TLSOptions.client()
		node.set_tls_options(tls)
		node.set_tls_options(null)
		assert_push_error("client TLS options")
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(mock.last_call["options"].tls_options, tls)


## The node forwards call arguments as-is and passes its properties to the
## client as a per-request Options snapshot.
class TestDelegationAndSnapshot extends GutTest:
	var mock: C3Http.Mock
	var node: C3HTTPRequest

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()
		node = add_child_autofree(C3HTTPRequest.new())

	func after_each() -> void:
		mock.uninstall()

	func _last_options() -> C3Http.Options:
		return mock.last_call["options"]

	func test_call_arguments_forwarded() -> void:
		node.request(
			"https://example.com/path",
			PackedStringArray(["X-Custom: value"]),
			HTTPClient.METHOD_POST,
			"payload"
		)
		await wait_for_signal(node.request_completed, 2)
		assert_eq(mock.last_call["url"], "https://example.com/path")
		assert_eq(mock.last_call["method"], HTTPClient.METHOD_POST)
		assert_eq(
			mock.last_call["headers"], PackedStringArray(["X-Custom: value"])
		)
		assert_eq(mock.last_call["body"], "payload")

	func test_request_raw_forwards_bytes() -> void:
		var body := PackedByteArray([0, 1, 2, 255])
		node.request_raw(
			"https://example.com",
			PackedStringArray(),
			HTTPClient.METHOD_PUT,
			body
		)
		await wait_for_signal(node.request_completed, 2)
		assert_eq(mock.last_call["body"], body)
		assert_eq(mock.last_call["method"], HTTPClient.METHOD_PUT)

	func test_request_raw_default_method_is_get() -> void:
		# The native node's request_raw defaults to METHOD_GET — unlike
		# C3Http.request_raw, whose default is METHOD_POST.
		node.request_raw("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(mock.last_call["method"], HTTPClient.METHOD_GET)

	func test_options_mirror_properties() -> void:
		node.accept_gzip = false
		node.body_size_limit = 1024
		node.download_chunk_size = 4096
		node.download_file = "user://c3_node_test_dl.bin"
		node.max_redirects = 2
		node.timeout = 7.5
		node.use_threads = true
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		var opts := _last_options()
		assert_false(opts.accept_gzip)
		assert_eq(opts.body_size_limit, 1024)
		assert_eq(opts.download_chunk_size, 4096)
		assert_eq(opts.download_file, "user://c3_node_test_dl.bin")
		assert_eq(opts.max_redirects, 2)
		assert_eq(opts.timeout, 7.5)
		assert_true(opts.use_threads)

	func test_snapshot_immune_to_later_property_changes() -> void:
		node.timeout = 5.0
		node.request("https://example.com")
		node.timeout = 99.0
		await wait_for_signal(node.request_completed, 2)
		assert_eq(_last_options().timeout, 5.0)

	func test_cancellation_token_installed() -> void:
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_not_null(_last_options().cancellation_token)

	func test_internal_sinks_always_wired() -> void:
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_true(_last_options().on_progress.is_valid())
		assert_true(_last_options().on_status_changed.is_valid())

	func test_sse_sink_never_wired() -> void:
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_false(_last_options().on_sse_event.is_valid())


## Every request runs through one process-wide connection pool, invisibly to
## the caller — the node's keep-alive advantage over the native node.
class TestSessionWiring extends GutTest:
	var mock: C3Http.Mock

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()

	func after_each() -> void:
		mock.uninstall()

	func test_session_installed() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_not_null(mock.last_call["options"].session)

	func test_session_shared_across_requests_and_nodes() -> void:
		var a: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		var b: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		a.request("https://example.com")
		await wait_for_signal(a.request_completed, 2)
		b.request("https://example.com")
		await wait_for_signal(b.request_completed, 2)
		var first: C3Http.Session = mock.calls[0]["options"].session
		var second: C3Http.Session = mock.calls[1]["options"].session
		assert_eq(first, second)


## request_completed carries the native-shaped tuple, with the result taken
## verbatim from RequestError.result.
class TestRequestCompletedEmission extends GutTest:
	var mock: C3Http.Mock
	var node: C3HTTPRequest

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()
		node = add_child_autofree(C3HTTPRequest.new())
		watch_signals(node)

	func after_each() -> void:
		mock.uninstall()

	func test_success_emission() -> void:
		var preset := C3Http.Response.new()
		preset.ok = true
		preset.status = 201
		preset.headers = PackedStringArray(["X-A: 1"])
		preset.body = "hi".to_utf8_buffer()
		mock.stub().returns(preset)
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[
				HTTPRequest.RESULT_SUCCESS,
				201,
				PackedStringArray(["X-A: 1"]),
				"hi".to_utf8_buffer(),
			]
		)

	func test_timeout_result_forwarded() -> void:
		mock.stub().fail(C3Http.RequestError.timed_out("Timed out."))
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray(), PackedByteArray()]
		)

	func test_transport_result_forwarded() -> void:
		mock.stub().fail(C3Http.RequestError.transport("Down."))
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[
				HTTPRequest.RESULT_CONNECTION_ERROR,
				0,
				PackedStringArray(),
				PackedByteArray(),
			]
		)

	func test_client_result_override_forwarded() -> void:
		mock.stub().fail(C3Http.RequestError.client_error(
			"Cannot open download file.",
			HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN
		))
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[
				HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN,
				0,
				PackedStringArray(),
				PackedByteArray(),
			]
		)

	func test_non_2xx_emits_result_success_with_code() -> void:
		# The critical compatibility case: native reports a 404 as
		# RESULT_SUCCESS with 404 in response_code.
		var err := C3Http.RequestError.new()
		err.kind = C3Http.RequestError.Kind.HTTP
		err.status = 404
		err.message = "Request failed with status 404."
		err.result = HTTPRequest.RESULT_SUCCESS
		mock.stub().fail(err)
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted_with_parameters(
			node,
			"request_completed",
			[
				HTTPRequest.RESULT_SUCCESS,
				404,
				PackedStringArray(),
				PackedByteArray(),
			]
		)

	func test_no_emission_in_the_same_frame_as_request() -> void:
		# The native node always resolves deferred; a caller must be able to
		# start awaiting the signal after request() returns.
		mock.stub().ok()
		node.request("https://example.com")
		assert_signal_not_emitted(node, "request_completed")
		await wait_for_signal(node.request_completed, 2)
		assert_signal_emitted(node, "request_completed")


## cancel_request() halts the in-flight request silently — no signal, ready
## for a new request immediately — matching the native node.
class TestCancelSemantics extends GutTest:
	var hanging: HangingImpl

	func before_each() -> void:
		hanging = HangingImpl.new()
		C3Http._impl = hanging

	func after_each() -> void:
		C3Http._impl = C3Http._Impl.new()

	func test_cancel_request_cancels_the_token() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		node.request("https://example.com")
		# Let the flight reach the impl (the node defers one frame first).
		await wait_process_frames(2)
		node.cancel_request()
		assert_true(hanging.last_options.cancellation_token.is_cancelled())

	func test_cancelled_request_emits_nothing() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		watch_signals(node)
		node.request("https://example.com")
		node.cancel_request()
		await wait_process_frames(4)
		assert_signal_not_emitted(node, "request_completed")

	func test_superseded_response_emits_nothing() -> void:
		# Even if the impl resolves with a normal (non-cancelled) response
		# after cancel_request(), the stale flight must not emit.
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		watch_signals(node)
		node.request("https://example.com")
		node.cancel_request()
		hanging.released = true
		await wait_process_frames(4)
		assert_signal_not_emitted(node, "request_completed")

	func test_new_request_immediately_after_cancel_is_ok() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		node.request("https://example.com")
		node.cancel_request()
		assert_eq(node.request("https://example.com"), OK)

	func test_idle_cancel_is_a_no_op() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		node.cancel_request()
		assert_eq(node.request("https://example.com"), OK)

	func test_exiting_the_tree_cancels() -> void:
		var node: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		node.request("https://example.com")
		# Let the flight reach the impl (the node defers one frame first).
		await wait_process_frames(2)
		remove_child(node)
		assert_true(hanging.last_options.cancellation_token.is_cancelled())


## The polling getters mirror the native node, backed by internally wired
## progress and status sinks.
class TestPollingGetters extends GutTest:
	var impl: CallbackImpl
	var node: C3HTTPRequest

	func before_each() -> void:
		impl = CallbackImpl.new()
		C3Http._impl = impl
		node = add_child_autofree(C3HTTPRequest.new())

	func after_each() -> void:
		C3Http._impl = C3Http._Impl.new()

	func test_progress_backs_byte_getters() -> void:
		impl.progress_calls = [[1024, 4096]]
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(node.get_downloaded_bytes(), 1024)
		assert_eq(node.get_body_size(), 4096)

	func test_status_observable_mid_flight() -> void:
		impl.status_calls = [[HTTPClient.STATUS_BODY]]
		impl.hold_frames = 4
		node.request("https://example.com")
		await wait_process_frames(3)
		assert_eq(node.get_http_client_status(), HTTPClient.STATUS_BODY)
		await wait_for_signal(node.request_completed, 2)

	func test_status_disconnected_after_completion() -> void:
		impl.status_calls = [[HTTPClient.STATUS_BODY]]
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(
			node.get_http_client_status(), HTTPClient.STATUS_DISCONNECTED
		)

	func test_counters_reset_on_new_request() -> void:
		impl.progress_calls = [[1024, 4096]]
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		impl.progress_calls = []
		node.request("https://example.com")
		assert_eq(node.get_downloaded_bytes(), 0)
		assert_eq(node.get_body_size(), -1)
		await wait_for_signal(node.request_completed, 2)


## TLS and proxy configuration set through the native setter methods lands in
## the per-request Options.
class TestTlsAndProxyPassThrough extends GutTest:
	var mock: C3Http.Mock
	var node: C3HTTPRequest

	func before_each() -> void:
		mock = C3Http.Mock.new()
		mock.install()
		node = add_child_autofree(C3HTTPRequest.new())

	func after_each() -> void:
		mock.uninstall()

	func _last_options() -> C3Http.Options:
		return mock.last_call["options"]

	func test_tls_options_forwarded() -> void:
		var tls := TLSOptions.client()
		node.set_tls_options(tls)
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(_last_options().tls_options, tls)

	func test_http_proxy_forwarded() -> void:
		node.set_http_proxy("proxy.example", 8080)
		node.request("http://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(_last_options().http_proxy_host, "proxy.example")
		assert_eq(_last_options().http_proxy_port, 8080)

	func test_https_proxy_forwarded() -> void:
		node.set_https_proxy("proxy.example", 8443)
		node.request("https://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(_last_options().https_proxy_host, "proxy.example")
		assert_eq(_last_options().https_proxy_port, 8443)

	func test_proxy_unset_forwarded() -> void:
		node.set_http_proxy("proxy.example", 8080)
		node.set_http_proxy("", -1)
		node.request("http://example.com")
		await wait_for_signal(node.request_completed, 2)
		assert_eq(_last_options().http_proxy_host, "")
		assert_eq(_last_options().http_proxy_port, -1)


## Freeing the node while a request is in flight must not crash or log
## engine errors when the flight later resolves.
class TestFreeMidFlight extends GutTest:
	var hanging: HangingImpl

	func before_each() -> void:
		hanging = HangingImpl.new()
		C3Http._impl = hanging

	func after_each() -> void:
		C3Http._impl = C3Http._Impl.new()

	func test_free_mid_flight_is_safe() -> void:
		var node := C3HTTPRequest.new()
		add_child(node)
		node.request("https://example.com")
		await wait_process_frames(1)
		node.free()
		hanging.released = true
		await wait_process_frames(4)
		pass_test("flight resolved after free without engine errors")


# Serves keep-alive HTTP 200 responses on a loopback port, counting
# connections, so the live test below can observe pooled connection reuse.
class _LiveServer:
	var port := 0
	var connections := 0
	var _server := TCPServer.new()
	var _thread := Thread.new()
	var _stop := false

	func start() -> int:
		for candidate: int in range(39500, 39600):
			if _server.listen(candidate, "127.0.0.1") == OK:
				port = candidate
				break
		if port == 0:
			return 0
		_thread.start(_serve)
		return port

	func stop() -> void:
		_stop = true
		if _thread.is_started():
			_thread.wait_to_finish()
		_server.stop()

	func _serve() -> void:
		var deadline := Time.get_ticks_msec() + 5000
		var peers: Array[StreamPeerTCP] = []
		var buffers: Array[String] = []
		while not _stop and Time.get_ticks_msec() < deadline:
			if _server.is_connection_available():
				peers.append(_server.take_connection())
				buffers.append("")
				connections += 1
			for i: int in peers.size():
				var peer := peers[i]
				peer.poll()
				var n := peer.get_available_bytes()
				if n > 0:
					var r: Array = peer.get_data(n)
					buffers[i] += (r[1] as PackedByteArray).get_string_from_utf8()
				if "\r\n\r\n" in buffers[i]:
					buffers[i] = ""
					peer.put_data((
						"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n"
						+ "Connection: keep-alive\r\n\r\nhello"
					).to_utf8_buffer())
			OS.delay_msec(2)
		for peer: StreamPeerTCP in peers:
			peer.disconnect_from_host()


## End-to-end run against a real loopback server through the real impl —
## no test doubles — proving the node works and the shared pool reuses the
## connection across sequential requests from different nodes.
class TestLiveNodeRequest extends GutTest:
	var _server: _LiveServer

	func before_each() -> void:
		_server = _LiveServer.new()

	func after_each() -> void:
		_server.stop()

	func test_two_nodes_share_one_connection() -> void:
		var port := _server.start()
		assert_ne(port, 0, "server failed to bind a port")
		var url := "http://127.0.0.1:%d/" % port
		var a: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		var b: C3HTTPRequest = add_child_autofree(C3HTTPRequest.new())
		watch_signals(a)
		watch_signals(b)
		a.timeout = 5.0
		b.timeout = 5.0
		assert_eq(a.request(url), OK)
		await wait_for_signal(a.request_completed, 5)
		assert_eq(b.request(url), OK)
		await wait_for_signal(b.request_completed, 5)
		assert_signal_emitted_with_parameters(
			a,
			"request_completed",
			[
				HTTPRequest.RESULT_SUCCESS,
				200,
				get_signal_parameters(a, "request_completed")[2],
				"hello".to_utf8_buffer(),
			]
		)
		assert_signal_emitted_with_parameters(
			b,
			"request_completed",
			[
				HTTPRequest.RESULT_SUCCESS,
				200,
				get_signal_parameters(b, "request_completed")[2],
				"hello".to_utf8_buffer(),
			]
		)
		assert_eq(
			_server.connections,
			1,
			"the second node should reuse the pooled connection"
		)
