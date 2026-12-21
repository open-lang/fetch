use index {
    new_client, get,
    parse_next_link, collect_pages_link, collect_pages_cursor,
    mock_transport, ok_response, json_response,
}

test "parse_next_link extracts rel=next URL" {
    let hdr = "<https://api.example.com/items?page=1>; rel=\"prev\", <https://api.example.com/items?page=3>; rel=\"next\""
    assert_eq(parse_next_link(hdr), "https://api.example.com/items?page=3")
    assert_eq(parse_next_link("<https://api.example.com/items?page=1>; rel=\"prev\""), ())
}

test "collect_pages_link follows Link headers" {
    let client = new_client({
        transport: mock_transport((req) => {
            if str.contains(req.url, "page=2") => Ok(ok_response(200, "p2"))
            else => Ok(ok_response(200, "p1", #{ "link": "<https://api.example.com/items?page=2>; rel=\"next\"" }))
        }),
    })
    let pages = unwrap(collect_pages_link(client, get("https://api.example.com/items?page=1")))
    assert_eq(map(pages, (p) => p.body), ["p1", "p2"])
}

test "collect_pages_cursor follows next_cursor JSON field" {
    let client = new_client({
        transport: mock_transport((req) => {
            if str.contains(req.url, "cursor=c2") => Ok(json_response(200, #{ "items": [3], "next": () }))
            else => Ok(json_response(200, #{ "items": [1, 2], "next": "c2" }))
        }),
    })
    let pages = unwrap(collect_pages_cursor(
        client,
        get("https://api.example.com/items"),
        (resp) => unwrap(json.parse(resp.body)).next
    ))
    assert_eq(len(pages), 2)
}
