//! Client configuration, live stdlib http transport, and middleware pipeline runner.

use lib.error { FetchError, Cancelled, classify_http_error }
use lib.request { HttpRequest, HttpResponse, build_url }

share type Client = {
    base_url: String,
    headers: Map,
    bearer: String | (),
    basic: Any,
    timeout_ms: Int,
    pin_sha256: Any,
    transport: Any,
    middlewares: [Any],
    clock: Any,
    sleep: Any,
}

fn as_map(value) -> Map = {
    let ty = typeof(value)
    if ty == "Map" => value
    else if ty == "Object" || ty == "JsonObject" => fold(map_keys(value), #{}, (acc, k) => map_set(acc, k, map_get(value, k)))
    else => #{}
}

fn normalize_headers(headers) -> Map = {
    let m = as_map(headers)
    let mut out = #{}
    for k in map_keys(m) {
        out = map_set(out, str.to_lower(k), to_string(map_get(m, k)))
    }
    out
}

share fn live_transport(req: HttpRequest) -> Result<HttpResponse, FetchError> = {
    if req.cancel != () && cancel.is_set(req.cancel) => return Err(Cancelled)
    let timeout_ms = req.timeout_ms ?? 30000
    let mut opts = #{ "timeout_ms": timeout_ms }
    if len(map_keys(req.headers)) > 0 => { opts = map_set(opts, "headers", req.headers) }
    if req.bearer != () => { opts = map_set(opts, "bearer", req.bearer) }
    if req.basic != () => { opts = map_set(opts, "basic", req.basic) }
    if req.bytes => { opts = map_set(opts, "bytes", true) }
    if req.pin_sha256 != () => { opts = map_set(opts, "pin_sha256", req.pin_sha256) }

    let raw_res = if req.body == () => http.request(req.method, req.url, "", opts)
        else => http.request(req.method, req.url, req.body, opts)

    match raw_res {
        Ok(r) => Ok({
            status: r.status,
            body: r.body,
            headers: normalize_headers(r.headers ?? #{}),
            success: r.status >= 200 && r.status < 300,
        }),
        Err(msg) => Err(classify_http_error(msg, timeout_ms)),
    }
}

fn default_clock() -> Int = time.now_ms()
fn default_sleep(ms: Int) = if ms > 0 => time.sleep(ms)

share fn new_client(opts = {}) -> Client = {
    base_url: opts.base_url ?? "",
    headers: normalize_headers(opts.headers ?? #{}),
    bearer: opts.bearer ?? (),
    basic: opts.basic ?? (),
    timeout_ms: opts.timeout_ms ?? 30000,
    pin_sha256: opts.pin_sha256 ?? (),
    transport: opts.transport ?? live_transport,
    middlewares: opts.middlewares ?? [],
    clock: opts.clock ?? default_clock,
    sleep: opts.sleep ?? default_sleep,
}

share fn use_middleware(client: Client, mw) -> Client =
    { ...client, middlewares: client.middlewares + [mw] }

fn apply_client_defaults(client: Client, req: HttpRequest) -> Result<HttpRequest, FetchError> = {
    let full_url = build_url(client.base_url, req.url, req.query)?
    let merged_headers = map_merge(client.headers, req.headers)
    Ok({
        ...req,
        url: full_url,
        query: #{},
        headers: merged_headers,
        timeout_ms: req.timeout_ms ?? client.timeout_ms,
        bearer: req.bearer ?? client.bearer,
        basic: req.basic ?? client.basic,
        pin_sha256: req.pin_sha256 ?? client.pin_sha256,
    })
}

share fn send(client: Client, req: HttpRequest) -> Result<HttpResponse, FetchError> = {
    if req.cancel != () && cancel.is_set(req.cancel) => return Err(Cancelled)
    let prepared = apply_client_defaults(client, req)?
    let mut next = client.transport
    let mut idx = len(client.middlewares) - 1
    while idx >= 0 {
        let mw = client.middlewares[idx]
        let cur_next = next
        next = (r) => mw(client, r, cur_next)
        idx = idx - 1
    }
    next(prepared)
}
