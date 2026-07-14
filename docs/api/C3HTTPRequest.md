# C3HTTPRequest

**Inherits:** [`Node`](https://docs.godotengine.org/en/stable/classes/class_node.html)

A drop-in replacement for the `HTTPRequest` node, backed by [`C3Http`](C3Http.md).

## Description

Mirrors the native node's properties, methods, and [`request_completed`](#signal-request_completed) signal, so existing `HTTPRequest` call sites work unchanged. The gains are under the hood: every C3HTTPRequest in the process shares one connection pool, so repeated requests to the same host reuse a keep-alive connection instead of paying connection setup (and TLS handshake) each time.  Known divergences from `HTTPRequest`: [`accept_gzip`](#property-accept_gzip) advertises and decodes only gzip, never deflate; and `RESULT_CHUNKED_BODY_SIZE_MISMATCH` is never produced (such drops surface as `RESULT_CONNECTION_ERROR`).

## Properties

| Type | Name | Default |
|------|------|---------|
| [`bool`](https://docs.godotengine.org/en/stable/classes/class_bool.html) | [`accept_gzip`](#property-accept_gzip) | `true` |
| [`int`](https://docs.godotengine.org/en/stable/classes/class_int.html) | [`body_size_limit`](#property-body_size_limit) | `-1` |
| [`int`](https://docs.godotengine.org/en/stable/classes/class_int.html) | [`download_chunk_size`](#property-download_chunk_size) | `65536` |
| [`String`](https://docs.godotengine.org/en/stable/classes/class_string.html) | [`download_file`](#property-download_file) | `""` |
| [`int`](https://docs.godotengine.org/en/stable/classes/class_int.html) | [`max_redirects`](#property-max_redirects) | `8` |
| [`float`](https://docs.godotengine.org/en/stable/classes/class_float.html) | [`timeout`](#property-timeout) | `0.0` |
| [`bool`](https://docs.godotengine.org/en/stable/classes/class_bool.html) | [`use_threads`](#property-use_threads) | `false` |

## Methods

| Returns | Signature |
|---------|-----------|
| `Error` | <code><a href="#method-request">request</a>(url: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>, custom_headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a> = PackedStringArray(), method: HTTPClient.Method = 0, request_data: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a> = &quot;&quot;)</code> |
| `Error` | <code><a href="#method-request_raw">request_raw</a>(url: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>, custom_headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a> = PackedStringArray(), method: HTTPClient.Method = 0, request_data_raw: <a href="https://docs.godotengine.org/en/stable/classes/class_packedbytearray.html">PackedByteArray</a> = PackedByteArray())</code> |
| `void` | <code><a href="#method-cancel_request">cancel_request</a>()</code> |
| `HTTPClient.Status` | <code><a href="#method-get_http_client_status">get_http_client_status</a>()</code> |
| [`int`](https://docs.godotengine.org/en/stable/classes/class_int.html) | <code><a href="#method-get_body_size">get_body_size</a>()</code> |
| [`int`](https://docs.godotengine.org/en/stable/classes/class_int.html) | <code><a href="#method-get_downloaded_bytes">get_downloaded_bytes</a>()</code> |
| `void` | <code><a href="#method-set_tls_options">set_tls_options</a>(client_options: <a href="https://docs.godotengine.org/en/stable/classes/class_tlsoptions.html">TLSOptions</a>)</code> |
| `void` | <code><a href="#method-set_http_proxy">set_http_proxy</a>(host: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>, port: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>)</code> |
| `void` | <code><a href="#method-set_https_proxy">set_https_proxy</a>(host: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>, port: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>)</code> |

## Signals

| Signal |
|--------|
| <code><a href="#signal-request_completed">request_completed</a>(result: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>, response_code: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>, headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a>, body: <a href="https://docs.godotengine.org/en/stable/classes/class_packedbytearray.html">PackedByteArray</a>)</code> |

## Property Descriptions

<a id="property-accept_gzip"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_bool.html">bool</a> accept_gzip = true</code>

If `true`, gzipped responses are decompressed automatically. Unlike the native node, deflate is never advertised or decoded.

<a id="property-body_size_limit"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a> body_size_limit = -1</code>

Maximum allowed response body size in bytes. `-1` means unlimited.

<a id="property-download_chunk_size"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a> download_chunk_size = 65536</code>

The size of the buffer used and maximum bytes to read per iteration.

<a id="property-download_file"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a> download_file = &quot;&quot;</code>

The file to download the response body into. Leave empty to keep the body in memory.

<a id="property-max_redirects"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a> max_redirects = 8</code>

Maximum number of allowed redirects.

<a id="property-timeout"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_float.html">float</a> timeout = 0.0</code>

The duration in seconds to wait before the request times out. `0.0` disables the timeout.

<a id="property-use_threads"></a>

### <code><a href="https://docs.godotengine.org/en/stable/classes/class_bool.html">bool</a> use_threads = false</code>

If `true`, the request runs on a background thread.

## Method Descriptions

<a id="method-request"></a>

### <code>request</code>

<pre><code>func request(
    url: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>,
    custom_headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a> = PackedStringArray(),
    method: HTTPClient.Method = 0,
    request_data: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a> = &quot;&quot;
) -> Error:</code></pre>

Creates a request on the underlying [`C3Http`](C3Http.md) client. Returns `OK` if the request was successfully started (this does not imply the server responded), `ERR_UNCONFIGURED` if not in the tree, `ERR_BUSY` if still processing a previous request, `ERR_INVALID_PARAMETER` if the URL is missing an `http(s)://` scheme or cannot be parsed, or `ERR_CANT_CONNECT` for a host too short to ever be valid — in which case [`request_completed`](#signal-request_completed) still fires with `RESULT_CANT_CONNECT`, exactly like the native node. The outcome arrives via [`request_completed`](#signal-request_completed).

<a id="method-request_raw"></a>

### <code>request_raw</code>

<pre><code>func request_raw(
    url: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>,
    custom_headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a> = PackedStringArray(),
    method: HTTPClient.Method = 0,
    request_data_raw: <a href="https://docs.godotengine.org/en/stable/classes/class_packedbytearray.html">PackedByteArray</a> = PackedByteArray()
) -> Error:</code></pre>

Creates a request on the underlying [`C3Http`](C3Http.md) client using a raw byte array as the request body. Same return values as [`request()`](#method-request).

<a id="method-cancel_request"></a>

### <code>cancel_request</code>

<pre><code>func cancel_request() -> void:</code></pre>

Cancels the current request, if any. No signal is emitted for a cancelled request, matching the native node.

<a id="method-get_http_client_status"></a>

### <code>get_http_client_status</code>

<pre><code>func get_http_client_status() -> HTTPClient.Status:</code></pre>

Returns the current status of the underlying connection, or `STATUS_DISCONNECTED` when no request is in flight.

<a id="method-get_body_size"></a>

### <code>get_body_size</code>

<pre><code>func get_body_size() -> <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>:</code></pre>

Returns the response body length of the request in flight, or `-1` when unknown (e.g. a chunked response, or no request).

<a id="method-get_downloaded_bytes"></a>

### <code>get_downloaded_bytes</code>

<pre><code>func get_downloaded_bytes() -> <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>:</code></pre>

Returns the number of bytes this node downloaded for the request in flight.

<a id="method-set_tls_options"></a>

### <code>set_tls_options</code>

<pre><code>func set_tls_options(client_options: <a href="https://docs.godotengine.org/en/stable/classes/class_tlsoptions.html">TLSOptions</a>) -> void:</code></pre>

Sets the `TLSOptions` to be used when connecting. Server-mode and null options are rejected with an error, matching the native node.

<a id="method-set_http_proxy"></a>

### <code>set_http_proxy</code>

<pre><code>func set_http_proxy(
    host: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>,
    port: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>
) -> void:</code></pre>

Sets the proxy server for HTTP requests. Pass an empty `host` or a `port` of `-1` to clear the proxy.

<a id="method-set_https_proxy"></a>

### <code>set_https_proxy</code>

<pre><code>func set_https_proxy(
    host: <a href="https://docs.godotengine.org/en/stable/classes/class_string.html">String</a>,
    port: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>
) -> void:</code></pre>

Sets the proxy server for HTTPS requests. Pass an empty `host` or a `port` of `-1` to clear the proxy.

## Signal Descriptions

<a id="signal-request_completed"></a>

### <code>request_completed(result: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>, response_code: <a href="https://docs.godotengine.org/en/stable/classes/class_int.html">int</a>, headers: <a href="https://docs.godotengine.org/en/stable/classes/class_packedstringarray.html">PackedStringArray</a>, body: <a href="https://docs.godotengine.org/en/stable/classes/class_packedbytearray.html">PackedByteArray</a>)</code>

Emitted when a request is completed. Mirrors the native `request_completed` exactly, including reporting a non-2xx response as `RESULT_SUCCESS` with the status in `response_code`.
