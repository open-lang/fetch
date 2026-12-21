use index {
    new_client, get, with_header, with_bearer,
    parse_next_link, collect_pages_link, collect_pages_cursor,
    InvalidUrl, mock_transport, recording_transport, ok_response, json_response,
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

test "regression: parse_next_link handles commas in URLs and multi-token rel, each_page_link preserves headers and resolves relative path" {
    let hdr = "<https://api.example.com/items?a=1,2>; rel=\"prev next\", <https://api.example.com/last>; rel=\"last\""
    assert_eq(parse_next_link(hdr), "https://api.example.com/items?a=1,2")

    let rec = recording_transport(mock_transport((req) => {
        if str.contains(req.url, "page=2") => Ok(ok_response(200, "p2"))
        else => Ok(ok_response(200, "p1", #{ "link": "</items?page=2>; rel=\"next\"" }))
    }))
    let client = new_client({ transport: rec.transport })
    let init_req = get("https://api.example.com/items?page=1")
        |> with_header("x-trace", "abc")
        |> with_bearer("tok123")
    let pages = unwrap(collect_pages_link(client, init_req))
    assert_eq(len(pages), 2)
    assert_eq(rec.requests()[1].url, "https://api.example.com/items?page=2")
    assert_eq(rec.requests()[1].headers["x-trace"], "abc")
    assert_eq(rec.requests()[1].bearer, "tok123")
}

test "a next link on another origin is refused, and gets no credentials" {
    let link = #{ "link": "<https://evil.example/items?page=2>; rel=\"next\"" }
    let rec = recording_transport(mock_transport((req) =>
        if str.contains(req.url, "evil") => Ok(ok_response(200, "p2")) else => Ok(ok_response(200, "p1", link))))
    let client = new_client({ transport: rec.transport })
    let req = get("https://api.example.com/items") |> with_bearer("tok123")
    match collect_pages_link(client, req) {
        Err(InvalidUrl(why)) => assert_true(str.contains(why, "evil.example")),
        _ => assert_true(false),
    }
    assert_eq(rec.count(), 1)
    assert_eq(len(unwrap(collect_pages_link(client, req, { allow_other_origins: true }))), 2)
}

test "relative next links resolve against the page, with a base_url too" {
    for (link, want) in [
        ("/v1/items?page=2", "https://api.example.com/v1/items?page=2"),
        ("?page=2", "https://api.example.com/v1/items?page=2"),
        ("more?page=2", "https://api.example.com/v1/more?page=2"),
        ("https://API.example.com:443/v1/items?page=2", "https://API.example.com:443/v1/items?page=2"),
    ] {
        let rec = recording_transport(mock_transport((req) =>
            if str.contains(req.url, "page=2") => Ok(ok_response(200, "p2"))
            else => Ok(ok_response(200, "p1", #{ "link": `<${link}>; rel="next"` }))))
        let client = new_client({ base_url: "https://api.example.com/v1", transport: rec.transport })
        assert_eq(len(unwrap(collect_pages_link(client, get("/items")))), 2)
        assert_eq(rec.requests()[1].url, want)
    }
}
