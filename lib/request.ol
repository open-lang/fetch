//! Immutable HTTP request builders, URL assembly, and typed response helpers.

use codec { decode_json as codec_decode_json }
use lib.error { FetchError, HttpStatus, DecodeError, InvalidUrl }

share type HttpRequest = {
    method: String,
    url: String,
    query: Map,
    headers: Map,
    body: Any,
    bytes: Bool,
    timeout_ms: Int | (),
    bearer: String | (),
    basic: Any,
    pin_sha256: Any,
    cancel: Any,
}

share type HttpResponse = {
    status: Int,
    body: Any,
    headers: Map,
    success: Bool,
}

fn as_map(value) -> Map = {
    let ty = typeof(value)
    if ty == "Map" => value
    else if ty == "Object" || ty == "JsonObject" => fold(map_keys(value), #{}, (acc, k) => map_set(acc, k, map_get(value, k)))
    else => #{}
}

share fn request(method: String, url: String) -> HttpRequest = {
    method: str.to_upper(method),
    url: url,
    query: #{},
    headers: #{},
    body: (),
    bytes: false,
    timeout_ms: (),
    bearer: (),
    basic: (),
    pin_sha256: (),
    cancel: (),
}

share fn get(url: String) -> HttpRequest = request("GET", url)
share fn post(url: String) -> HttpRequest = request("POST", url)
share fn put(url: String) -> HttpRequest = request("PUT", url)
share fn patch(url: String) -> HttpRequest = request("PATCH", url)
share fn delete(url: String) -> HttpRequest = request("DELETE", url)
share fn head(url: String) -> HttpRequest = request("HEAD", url)

share fn with_query(req: HttpRequest, params) -> HttpRequest =
    { ...req, query: map_merge(req.query, as_map(params)) }

share fn with_header(req: HttpRequest, name: String, value: String) -> HttpRequest =
    { ...req, headers: map_set(req.headers, str.to_lower(name), value) }

share fn with_headers(req: HttpRequest, headers) -> HttpRequest = {
    let m = as_map(headers)
    let mut next = req.headers
    for k in map_keys(m) {
        next = map_set(next, str.to_lower(k), to_string(map_get(m, k)))
    }
    { ...req, headers: next }
}

share fn with_body(req: HttpRequest, body) -> HttpRequest =
    { ...req, body: body }

share fn with_json(req: HttpRequest, value) -> HttpRequest = {
    let encoded = unwrap(json.stringify(value))
    req
        |> with_header("content-type", "application/json")
        |> with_body(encoded)
}

share fn with_bytes_response(req: HttpRequest) -> HttpRequest =
    { ...req, bytes: true }

share fn with_timeout(req: HttpRequest, ms: Int) -> HttpRequest =
    { ...req, timeout_ms: ms }

share fn with_cancel(req: HttpRequest, token) -> HttpRequest =
    { ...req, cancel: token }

share fn with_pin(req: HttpRequest, sha256) -> HttpRequest =
    { ...req, pin_sha256: sha256 }

share fn with_bearer(req: HttpRequest, token: String) -> HttpRequest =
    { ...req, bearer: token }

share fn with_basic(req: HttpRequest, user: String, password: String) -> HttpRequest =
    { ...req, basic: (user, password) }

share fn is_absolute_url(url: String) -> Bool =
    str.starts_with(url, "http://") || str.starts_with(url, "https://")

share fn build_url(base_url: String, path_or_url: String, query: Map) -> Result<String, FetchError> = {
    let joined = if is_absolute_url(path_or_url) || base_url == "" => path_or_url
        else => {
            let trimmed_base = str.trim_end(base_url)
            let b = if str.ends_with(trimmed_base, "/") => str.substring(trimmed_base, 0, str.length(trimmed_base) - 1) else => trimmed_base
            let p = if str.starts_with(path_or_url, "/") => path_or_url else => "/" + path_or_url
            b + p
        }
    let clean_query = fold(map_keys(query), #{}, (acc, k) => {
        let v = map_get(query, k)
        if v == () => acc else => map_set(acc, k, v)
    })
    let with_q = if len(map_keys(clean_query)) == 0 => joined
        else => {
            let qs = http.encode_query(clean_query)
            let hash_idx = str.index_of(joined, "#")
            let before_frag = if hash_idx != () => str.substring(joined, 0, hash_idx) else => joined
            let frag_part = if hash_idx != () => str.substring(joined, hash_idx, str.length(joined)) else => ""
            let sep = if str.contains(before_frag, "?") => "&" else => "?"
            `${before_frag}${sep}${qs}${frag_part}`
        }
    match http.parse_url(with_q) {
        Ok(_) => Ok(with_q),
        Err(err) => Err(InvalidUrl(`${with_q}: ${err}`)),
    }
}

share fn is_ok_status(resp: HttpResponse) -> Bool =
    resp.status >= 200 && resp.status < 300

share fn expect_status(res: Result<HttpResponse, FetchError>, allowed: [Int]) -> Result<HttpResponse, FetchError> = {
    let resp = res?
    if contains(allowed, resp.status) => Ok(resp)
    else => Err(HttpStatus(resp.status, to_string(resp.body), resp.headers))
}

share fn expect_ok(res: Result<HttpResponse, FetchError>) -> Result<HttpResponse, FetchError> = {
    let resp = res?
    if is_ok_status(resp) => Ok(resp)
    else => Err(HttpStatus(resp.status, to_string(resp.body), resp.headers))
}

share fn decode_text(res: Result<HttpResponse, FetchError>) -> Result<String, FetchError> = {
    let resp = expect_ok(res)?
    Ok(to_string(resp.body))
}

share fn decode_json(res: Result<HttpResponse, FetchError>, schema) -> Result<Any, FetchError> = {
    let resp = expect_ok(res)?
    match codec_decode_json(schema, to_string(resp.body)) {
        Ok(val) => Ok(val),
        Err(err) => Err(DecodeError(err)),
    }
}
