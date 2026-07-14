class_name C3HTTPRequest
extends Node
## A drop-in replacement for the [HTTPRequest] node, backed by [C3Http].
##
## Mirrors the native node's properties, methods, and
## [signal C3HTTPRequest.request_completed] signal, so existing
## [HTTPRequest] call sites work unchanged. The gains are under the hood:
## every C3HTTPRequest in the process shares one connection pool, so repeated
## requests to the same host reuse a keep-alive connection instead of paying
## connection setup (and TLS handshake) each time.
##
## Known divergences from [HTTPRequest]: [member accept_gzip] advertises and
## decodes only gzip, never deflate; and
## [constant HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH] is never
## produced (such drops surface as
## [constant HTTPRequest.RESULT_CONNECTION_ERROR]).

## Emitted when a request is completed. Mirrors the native
## [signal HTTPRequest.request_completed] exactly, including reporting a
## non-2xx response as [constant HTTPRequest.RESULT_SUCCESS] with the status
## in [param response_code].
signal request_completed(
	result: int,
	response_code: int,
	headers: PackedStringArray,
	body: PackedByteArray
)

## If [code]true[/code], gzipped responses are decompressed automatically.
## Unlike the native node, deflate is never advertised or decoded.
@export var accept_gzip := true
## Maximum allowed response body size in bytes. [code]-1[/code] means unlimited.
@export var body_size_limit := -1
## The size of the buffer used and maximum bytes to read per iteration.
@export var download_chunk_size := 65536
## The file to download the response body into. Leave empty to keep the body
## in memory.
@export var download_file := ""
## Maximum number of allowed redirects.
@export var max_redirects := 8
## The duration in seconds to wait before the request times out.
## [code]0.0[/code] disables the timeout.
@export var timeout := 0.0
## If [code]true[/code], the request runs on a background thread.
@export var use_threads := false

# One pool for every C3HTTPRequest in the process. Safe to share: the pool
# keys connections by host, port, TLS configuration, and proxy, so nodes with
# different settings never receive each other's sockets.
static var _shared_session := C3Http.Session.new()

var _requesting := false
# Generation counter: bumped on every launch and cancel so a stale coroutine
# resuming after cancel_request() (or a superseding request) can tell it no
# longer owns the node's state.
var _request_id := 0
var _token: C3Http.CancellationToken = null
var _tls_options: TLSOptions = null
var _http_proxy_host := ""
var _http_proxy_port := -1
var _https_proxy_host := ""
var _https_proxy_port := -1
var _client_status := HTTPClient.STATUS_DISCONNECTED
var _downloaded_bytes := 0
var _body_size := -1


func _notification(what: int) -> void:
	# The native node cancels its request when leaving the tree; PREDELETE
	# covers free() on a node that was never in the tree.
	if what == NOTIFICATION_EXIT_TREE or what == NOTIFICATION_PREDELETE:
		cancel_request()


## Creates a request on the underlying [C3Http] client. Returns [constant OK]
## if the request was successfully started (this does not imply the server
## responded), [constant ERR_UNCONFIGURED] if not in the tree,
## [constant ERR_BUSY] if still processing a previous request,
## [constant ERR_INVALID_PARAMETER] if the URL is missing an
## [code]http(s)://[/code] scheme or cannot be parsed, or
## [constant ERR_CANT_CONNECT] for a host too short to ever be valid — in
## which case [signal C3HTTPRequest.request_completed] still fires with
## [constant HTTPRequest.RESULT_CANT_CONNECT], exactly like the native node.
## The outcome arrives via [signal C3HTTPRequest.request_completed].
func request(
	url: String,
	custom_headers: PackedStringArray = PackedStringArray(),
	method: HTTPClient.Method = HTTPClient.METHOD_GET,
	request_data: String = ""
) -> Error:
	return _start(url, custom_headers, method, request_data)


## Creates a request on the underlying [C3Http] client using a raw byte array
## as the request body. Same return values as [method request].
func request_raw(
	url: String,
	custom_headers: PackedStringArray = PackedStringArray(),
	method: HTTPClient.Method = HTTPClient.METHOD_GET,
	request_data_raw: PackedByteArray = PackedByteArray()
) -> Error:
	return _start(url, custom_headers, method, request_data_raw)


## Cancels the current request, if any. No signal is emitted for a cancelled
## request, matching the native node.
func cancel_request() -> void:
	if not _requesting:
		return
	_token.cancel()
	_request_id += 1
	_requesting = false
	_client_status = HTTPClient.STATUS_DISCONNECTED


## Returns the current status of the underlying connection, or
## [constant HTTPClient.STATUS_DISCONNECTED] when no request is in flight.
func get_http_client_status() -> HTTPClient.Status:
	return _client_status


## Returns the response body length of the request in flight, or
## [code]-1[/code] when unknown (e.g. a chunked response, or no request).
func get_body_size() -> int:
	return _body_size


## Returns the number of bytes this node downloaded for the request in flight.
func get_downloaded_bytes() -> int:
	return _downloaded_bytes


## Sets the [TLSOptions] to be used when connecting. Server-mode and null
## options are rejected with an error, matching the native node.
func set_tls_options(client_options: TLSOptions) -> void:
	if client_options == null or client_options.is_server():
		push_error(
			"Invalid TLS options: only client TLS options are accepted."
		)
		return
	_tls_options = client_options


## Sets the proxy server for HTTP requests. Pass an empty [param host] or a
## [param port] of [code]-1[/code] to clear the proxy.
func set_http_proxy(host: String, port: int) -> void:
	_http_proxy_host = host
	_http_proxy_port = port


## Sets the proxy server for HTTPS requests. Pass an empty [param host] or a
## [param port] of [code]-1[/code] to clear the proxy.
func set_https_proxy(host: String, port: int) -> void:
	_https_proxy_host = host
	_https_proxy_port = port


# Shared validate-and-launch path behind request() and request_raw().
# request_data is a String or PackedByteArray; the type picks the C3Http
# entry point so each keeps its native body handling.
func _start(
	url: String,
	custom_headers: PackedStringArray,
	method: HTTPClient.Method,
	request_data: Variant
) -> Error:
	if not is_inside_tree():
		return ERR_UNCONFIGURED
	if _requesting:
		return ERR_BUSY
	if not url.begins_with("http://") and not url.begins_with("https://"):
		return ERR_INVALID_PARAMETER
	var parsed: Variant = C3Http._impl._parse_url(url)
	if parsed == null:
		return ERR_INVALID_PARAMETER
	# Native rejects hosts shorter than its HOST_MIN_LEN (4) synchronously
	# with ERR_CANT_CONNECT while still emitting the deferred failure signal.
	# IPv6 literals are exempt: bracket-stripping can leave e.g. "::1".
	if parsed.host.length() < 4 and not parsed.host.contains(":"):
		push_error(
			'Host "%s" is too short (minimum 4 characters, as HTTPRequest).'
			% parsed.host
		)
		_requesting = true
		_request_id += 1
		_token = C3Http.CancellationToken.new()
		_reset_flight_state()
		_fail_deferred.call_deferred(
			_request_id, HTTPRequest.RESULT_CANT_CONNECT
		)
		return ERR_CANT_CONNECT
	_requesting = true
	_request_id += 1
	_token = C3Http.CancellationToken.new()
	_reset_flight_state()
	_launch(_request_id, url, custom_headers, method, request_data)
	return OK


# Fire-and-forget coroutine bridging C3Http's awaited Response to the signal.
# Deliberately called without await so _start() can return synchronously.
func _launch(
	id: int,
	url: String,
	custom_headers: PackedStringArray,
	method: HTTPClient.Method,
	request_data: Variant
) -> void:
	var options := _snapshot_options()
	# Never resolve in the same frame as request(): the native node always
	# emits deferred, and callers rely on being able to connect or await the
	# signal after request() returns. A synchronous impl (e.g. C3Http.Mock)
	# would otherwise emit before request() ever returned.
	await (Engine.get_main_loop() as SceneTree).process_frame
	var res: C3Http.Response
	if request_data is PackedByteArray:
		res = await C3Http.request_raw(
			url, custom_headers, method, request_data, options
		)
	else:
		res = await C3Http.request(
			url, custom_headers, method, request_data, options
		)
	if not is_instance_valid(self):
		return
	if id != _request_id:
		# Superseded by cancel_request() (possibly followed by a new request);
		# the node's state is no longer this coroutine's to touch.
		return
	_requesting = false
	# Only the connection status resets here: the byte counters stay readable
	# after completion (like the native node) and reset on the next request.
	_client_status = HTTPClient.STATUS_DISCONNECTED
	if res.error != null and res.error.kind == C3Http.RequestError.Kind.CANCELLED:
		return
	var result := HTTPRequest.RESULT_SUCCESS if res.ok else res.error.result
	var code := res.status if res.ok else res.error.status
	request_completed.emit(result, code, res.headers, res.body)


# Completes a request that failed native-style synchronous validation:
# clears the busy state and emits the failure, unless a cancel (or a newer
# request) superseded it in the meantime.
func _fail_deferred(id: int, result: HTTPRequest.Result) -> void:
	if id != _request_id:
		return
	_requesting = false
	request_completed.emit(result, 0, PackedStringArray(), PackedByteArray())


# Builds the per-request Options from the node's current property values, so
# property changes made while a request is in flight don't affect it.
func _snapshot_options() -> C3Http.Options:
	var options := C3Http.Options.new()
	options.accept_gzip = accept_gzip
	options.body_size_limit = body_size_limit
	options.download_chunk_size = download_chunk_size
	options.download_file = download_file
	options.max_redirects = max_redirects
	options.timeout = timeout
	options.use_threads = use_threads
	options.tls_options = _tls_options
	options.http_proxy_host = _http_proxy_host
	options.http_proxy_port = _http_proxy_port
	options.https_proxy_host = _https_proxy_host
	options.https_proxy_port = _https_proxy_port
	options.cancellation_token = _token
	options.session = _shared_session
	# Wired unconditionally: these sinks back the polling getters
	# (get_downloaded_bytes / get_body_size / get_http_client_status), which
	# must work whether or not anyone observes the request.
	options.on_progress = _on_progress
	options.on_status_changed = _on_status_changed
	return options


func _reset_flight_state() -> void:
	_client_status = HTTPClient.STATUS_DISCONNECTED
	_downloaded_bytes = 0
	_body_size = -1


func _on_progress(bytes_received: int, total_bytes: int) -> void:
	_downloaded_bytes = bytes_received
	_body_size = total_bytes


func _on_status_changed(status: HTTPClient.Status) -> void:
	_client_status = status
