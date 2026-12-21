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
    status,
    body,
    headers: lower_headers(headers),
    success: status >= 200 && status < 300,
}

share fn json_response(status: Int, value, headers = #{}) -> HttpResponse = {
    let hdrs = map_set(lower_headers(headers), "content-type", "application/json")
    {
        status,
        body: unwrap(json.stringify(value)),
        headers: hdrs,
        success: status >= 200 && status < 300,
    }
}

share fn mock_transport(handler) =
    (req) => handler(req)

share fn sequence_transport(responses: [Any]) = {
    let idx_cell = cell(0)
    (req) => {
        if len(responses) == 0 => return Err(NetworkError("sequence_transport has no responses"))
        let i = cell.get(idx_cell)
        cell.set(idx_cell, i + 1)
        let pick = if i < len(responses) => responses[i] else => responses[len(responses) - 1]
        if typeof(pick) == "Result" => pick
        else => Ok(pick)
    }
}

share fn recording_transport(inner) = {
    let log = cell([])
    let transport = (req) => {
        cell.update(log, (xs) => xs + [req])
        inner(req)
    }
    {
        transport,
        requests: () => cell.get(log),
        count: () -> Int => len(cell.get(log)),
        clear: () => cell.set(log, []),
    }
}

share fn fake_clock(start_ms: Int = 1000) = {
    let now_cell = cell(start_ms)
    let sleeps_cell = cell([])
    {
        now: () -> Int => cell.get(now_cell),
        advance: (ms: Int) => cell.update(now_cell, (t) => t + ms),
        sleep: (ms: Int) => {
            if ms > 0 => {
                cell.update(sleeps_cell, (xs) => xs + [ms])
                cell.update(now_cell, (t) => t + ms)
            }
        },
        sleeps: () -> [Int] => cell.get(sleeps_cell),
    }
}
