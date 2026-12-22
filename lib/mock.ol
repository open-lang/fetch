//! Deterministic mock transports, request recorder, and fake clock for tests.

use lib.error { FetchError, NetworkError }
use lib.request { HttpRequest, HttpResponse }

fn lower_headers(headers) -> Map = {
    let ty = typeof(headers)
    if ty != "Map" && ty != "Object" && ty != "JsonObject" => return #{}
    let mut out = #{}
    for k in map_keys(headers) {
        out = map_set(out, str.to_lower(k), to_string(map_get(headers, k)))
    }
    out
}

share fn ok_response(status: Int, body, headers = #{}) -> HttpResponse = {
    status: status,
    body: body,
    headers: lower_headers(headers),
    success: status >= 200 && status < 300,
}

share fn json_response(status: Int, value, headers = #{}) -> HttpResponse = {
    let hdrs = map_set(lower_headers(headers), "content-type", "application/json")
    {
        status: status,
        body: unwrap(json.stringify(value)),
        headers: hdrs,
        success: status >= 200 && status < 300,
    }
}

share fn mock_transport(handler) =
    (req) => handler(req)

share fn sequence_transport(responses: [Any]) = {
    let idx_cell = shared.new(0)
    (req) => {
        if len(responses) == 0 => return Err(NetworkError("sequence_transport has no responses"))
        let i = shared.swap(idx_cell, (n) => n + 1) - 1
        let pick = if i < len(responses) => responses[i] else => responses[len(responses) - 1]
        if typeof(pick) == "Result" => pick
        else => Ok(pick)
    }
}

share fn recording_transport(inner) = {
    let log = shared.new([])
    let transport = (req) => {
        shared.swap(log, (xs) => xs + [req])
        inner(req)
    }
    {
        transport: transport,
        requests: () => shared.get(log),
        count: () -> Int => len(shared.get(log)),
        clear: () => shared.set(log, []),
    }
}

share fn fake_clock(start_ms: Int = 1000) = {
    let now_cell = shared.new(start_ms)
    let sleeps_cell = shared.new([])
    {
        now: () -> Int => shared.get(now_cell),
        advance: (ms: Int) => shared.swap(now_cell, (t) => t + ms),
        sleep: (ms: Int) => {
            if ms > 0 => {
                shared.swap(sleeps_cell, (xs) => xs + [ms])
                shared.swap(now_cell, (t) => t + ms)
            }
        },
        sleeps: () -> [Int] => shared.get(sleeps_cell),
    }
}
