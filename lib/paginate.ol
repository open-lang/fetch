//! RFC 8288 Link-header and cursor-based pagination helpers.

use lib.error { FetchError }
use lib.request { HttpRequest, HttpResponse, is_absolute_url, with_query, expect_ok }
use lib.client { Client, send }

fn split_link_entries(header: String) -> [String] = {
    let chars = str.chars(header)
    let mut parts = []
    let mut cur = ""
    let mut in_angle = false
    let mut in_quote = false
    for ch in chars {
        if ch == "<" && !in_quote => { in_angle = true; cur = cur + ch }
        else if ch == ">" && !in_quote => { in_angle = false; cur = cur + ch }
        else if ch == "\"" && !in_angle => { in_quote = !in_quote; cur = cur + ch }
        else if ch == "," && !in_angle && !in_quote => {
            if str.trim(cur) != "" => { parts = parts + [str.trim(cur)] }
            cur = ""
        } else => {
            cur = cur + ch
        }
    }
    if str.trim(cur) != "" => { parts = parts + [str.trim(cur)] }
    parts
}

fn has_next_rel(entry: String) -> Bool = {
    let close_idx = str.index_of(entry, ">")
    if close_idx == () => return false
    let params = str.split(str.substring(entry, close_idx + 1, str.length(entry)), ";")
    for raw_p in params {
        let p = str.trim(raw_p)
        let eq = str.index_of(p, "=")
        if eq != () => {
            let k = str.to_lower(str.trim(str.substring(p, 0, eq)))
            if k == "rel" => {
                let mut v = str.trim(str.substring(p, eq + 1, str.length(p)))
                if str.length(v) >= 2 && str.starts_with(v, "\"") && str.ends_with(v, "\"") => {
                    v = str.substring(v, 1, str.length(v) - 1)
                }
                let tokens = str.split(str.to_lower(v), " ")
                if contains(tokens, "next") => return true
            }
        }
    }
    false
}

fn origin_of(url: String) -> String =
    match http.parse_url(url) {
        Ok(parsed) => {
            let port_part = if parsed.port != () => `:${parsed.port}` else => ""
            `${parsed.scheme}://${parsed.host}${port_part}`
        },
        Err(_) => "",
    }

share fn parse_next_link(link_header: String) -> String | () = {
    for seg in split_link_entries(link_header) {
        if has_next_rel(seg) => {
            let start = str.index_of(seg, "<")
            let end = str.index_of(seg, ">")
            if start != () && end != () && end > start + 1 => {
                return str.substring(seg, start + 1, end)
            }
        }
    }
    ()
}

share fn each_page_link(client: Client, initial_req: HttpRequest, handler, opts = {}) -> Result<Int, FetchError> = {
    let max_pages = opts.max_pages ?? 100
    let mut cur_req = initial_req
    let mut pages = 0
    loop {
        if pages >= max_pages => break Ok(pages)
        let resp = expect_ok(send(client, cur_req))?
        pages = pages + 1
        let keep = handler(resp)
        if keep == false => break Ok(pages)
        let link_hdr = map_get(resp.headers, "link")
        let next_url = if link_hdr == () => () else => parse_next_link(to_string(link_hdr))
        if next_url == () => break Ok(pages)
        let resolved_next = if str.starts_with(next_url, "/") && client.base_url == "" && is_absolute_url(initial_req.url) =>
            origin_of(initial_req.url) + next_url
        else => next_url
        cur_req = { ...initial_req, url: resolved_next, query: #{} }
    }
}

share fn collect_pages_link(client: Client, initial_req: HttpRequest, opts = {}) -> Result<[HttpResponse], FetchError> = {
    let acc = cell([])
    let _ = each_page_link(client, initial_req, (resp) => {
        cell.update(acc, (xs) => xs + [resp])
        true
    }, opts)?
    Ok(cell.get(acc))
}

share fn each_page_cursor(client: Client, initial_req: HttpRequest, next_cursor_fn, handler, opts = {}) -> Result<Int, FetchError> = {
    let max_pages = opts.max_pages ?? 100
    let cursor_param = opts.cursor_param ?? "cursor"
    let mut cur_req = initial_req
    let mut pages = 0
    loop {
        if pages >= max_pages => break Ok(pages)
        let resp = expect_ok(send(client, cur_req))?
        pages = pages + 1
        let keep = handler(resp)
        if keep == false => break Ok(pages)
        let next_cur = next_cursor_fn(resp)
        if next_cur == () => break Ok(pages)
        cur_req = initial_req |> with_query(map_set(#{}, cursor_param, next_cur))
    }
}

share fn collect_pages_cursor(client: Client, initial_req: HttpRequest, next_cursor_fn, opts = {}) -> Result<[HttpResponse], FetchError> = {
    let acc = cell([])
    let _ = each_page_cursor(client, initial_req, next_cursor_fn, (resp) => {
        cell.update(acc, (xs) => xs + [resp])
        true
    }, opts)?
    Ok(cell.get(acc))
}
