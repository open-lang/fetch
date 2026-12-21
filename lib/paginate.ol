//! RFC 8288 Link-header and cursor-based pagination helpers.

use lib.error { FetchError }
use lib.request { HttpRequest, HttpResponse, get, with_query, expect_ok }
use lib.client { Client, send }

share fn parse_next_link(link_header: String) -> String | () = {
    let parts = str.split(link_header, ",")
    for raw in parts {
        let seg = str.trim(raw)
        if str.contains(seg, "rel=\"next\"") || str.contains(seg, "rel=next") => {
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
        cur_req = get(next_url)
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
