//! Endpoint specification builders and runtime caller used by @api.

use lib.error { FetchError, InvalidUrl }
use lib.request { request, with_query, with_json, expect_ok, decode_json }
use lib.client { Client, send }

share fn ep_spec(method: String, path: String, opts = {}) = {
    method: str.to_upper(method),
    path,
    query: opts.query ?? (),
    body: opts.body ?? (),
    response: opts.response ?? (),
}

share fn ep_get(path: String, opts = {}) = ep_spec("GET", path, opts)
share fn ep_post(path: String, opts = {}) = ep_spec("POST", path, opts)
share fn ep_put(path: String, opts = {}) = ep_spec("PUT", path, opts)
share fn ep_patch(path: String, opts = {}) = ep_spec("PATCH", path, opts)
share fn ep_delete(path: String, opts = {}) = ep_spec("DELETE", path, opts)

fn interpolate_path(template: String, params: Map) -> Result<String, FetchError> = {
    let chars = str.chars(template)
    let mut out = ""
    let mut i = 0
    let total = len(chars)
    while i < total {
        if chars[i] == "{" => {
            let mut j = i + 1
            while j < total && chars[j] != "}" { j = j + 1 }
            if j >= total => return Err(InvalidUrl(`unclosed '{' in path '${template}'`))
            let name = str.substring(template, i + 1, j)
            let val = map_get(params, name)
            if val == () => return Err(InvalidUrl(`missing path parameter '${name}' for '${template}'`))
            out = out + to_string(val)
            i = j + 1
        } else => {
            out = out + chars[i]
            i = i + 1
        }
    }
    Ok(out)
}

fn as_map(value) -> Map = {
    let ty = typeof(value)
    if ty == "Map" => value
    else if ty == "Object" || ty == "JsonObject" => fold(map_keys(value), #{}, (acc, k) => map_set(acc, k, map_get(value, k)))
    else => #{}
}

share fn call_endpoint(client: Client, base_url: String, ep, params = #{}) -> Result<Any, FetchError> = {
    let pm = as_map(params)
    let path_str = interpolate_path(ep.path, pm)?
    let full_target = if base_url == "" => path_str else => {
        let b = if str.ends_with(base_url, "/") => str.substring(base_url, 0, str.length(base_url) - 1) else => base_url
        let p = if str.starts_with(path_str, "/") => path_str else => "/" + path_str
        b + p
    }
    let mut req = request(ep.method, full_target)
    if map_has_key(pm, "query") => { req = req |> with_query(map_get(pm, "query")) }
    if map_has_key(pm, "body") => { req = req |> with_json(map_get(pm, "body")) }
    let res = send(client, req)
    if ep.response != () => decode_json(res, ep.response)
    else => expect_ok(res)
}
