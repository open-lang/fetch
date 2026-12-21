use codec { t_record, t_int, t_string }
use index {
    new_client, send, get, post, build_url,
    with_query, with_json, with_header, with_cancel,
    decode_json, expect_ok, expect_status,
    mock_transport, recording_transport, ok_response, json_response,
    Cancelled, HttpStatus, DecodeError,
}

test "request builder merges base_url, query, headers, json, and decodes via codec" {
    let rec = recording_transport(mock_transport((req) => {
        assert_eq(req.method, "POST")
        assert_eq(req.url, "https://api.example.com/v1/users?dry=true")
        assert_eq(req.bearer, "tok123")
        assert_eq(req.headers["content-type"], "application/json")
        Ok(json_response(201, #{ "id": 7, "name": "Ada" }))
    }))
    let client = new_client({
        base_url: "https://api.example.com/v1",
        bearer: "tok123",
        transport: rec.transport,
    })
    let user_schema = t_record({ id: t_int(), name: t_string() })
    let req = post("/users")
        |> with_query({ dry: true })
        |> with_header("x-trace", "abc")
        |> with_json({ name: "Ada" })

    let res = send(client, req)
    let user = unwrap(decode_json(res, user_schema))
    assert_eq(user.id, 7)
    assert_eq(user.name, "Ada")
    assert_eq(rec.count(), 1)
}

test "expect_ok, expect_status, cancellation, and decode errors" {
    let client = new_client({
        transport: mock_transport((req) => Ok(ok_response(404, "missing"))),
    })
    match expect_ok(send(client, get("https://example.com/x"))) {
        Err(HttpStatus(code, body, _)) => {
            assert_eq(code, 404)
            assert_eq(body, "missing")
        },
        _ => assert_true(false),
    }
    assert_true(is_ok(expect_status(send(client, get("https://example.com/x")), [404])))

    let tok = cancel.token()
    cancel.set(tok)
    match send(client, get("https://example.com/x") |> with_cancel(tok)) {
        Err(Cancelled) => assert_true(true),
        _ => assert_true(false),
    }

    let bad_client = new_client({
        transport: mock_transport((req) => Ok(json_response(200, #{ "id": "wrong" }))),
    })
    match decode_json(send(bad_client, get("https://example.com/u")), t_record({ id: t_int() })) {
        Err(DecodeError(_)) => assert_true(true),
        _ => assert_true(false),
    }
}

test "regression: build_url drops null query params and preserves fragment" {
    assert_eq(
        unwrap(build_url("https://example.com", "/docs#top", #{ "a": "1", "empty": () })),
        "https://example.com/docs?a=1#top"
    )
    assert_eq(
        unwrap(build_url("https://example.com", "/docs#top", #{ "empty": () })),
        "https://example.com/docs#top"
    )
}
