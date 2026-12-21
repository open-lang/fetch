use index {
    new_client, send, get, post, with_cancel, with_header, with_bearer, with_bytes_response,
    with_retry, with_rate_limit, with_circuit_breaker, with_cache, with_auth_refresh, with_logging,
    memory_cache, sqlite_cache, is_no_cache, is_no_store,
    mock_transport, sequence_transport, recording_transport, fake_clock, ok_response,
    Timeout, CircuitOpen, Cancelled, NetworkError,
}

test "with_retry honors Retry-After, backoff, idempotency, and cancellation" {
    let clk = fake_clock(0)
    let rec = recording_transport(sequence_transport([
        Ok(ok_response(429, "slow down", #{ "retry-after": "2" })),
        Err(Timeout(100)),
        Ok(ok_response(200, "ok")),
    ]))
    let client = new_client({ transport: rec.transport, clock: clk.now, sleep: clk.sleep })
        |> with_retry({ max_retries: 3, base_ms: 100 })

    let resp = unwrap(send(client, get("https://example.com/data")))
    assert_eq(resp.status, 200)
    assert_eq(rec.count(), 3)
    assert_eq(clk.sleeps()[0], 2000)

    let post_rec = recording_transport(sequence_transport([Ok(ok_response(503, "down")), Ok(ok_response(200, "ok"))]))
    let post_client = new_client({ transport: post_rec.transport, clock: clk.now, sleep: clk.sleep })
        |> with_retry({ max_retries: 2, base_ms: 50 })
    assert_eq(unwrap(send(post_client, post("https://example.com/submit"))).status, 503)
    assert_eq(post_rec.count(), 1)

    let tok = cancel.token()
    cancel.set(tok)
    match send(client, get("https://example.com/x") |> with_cancel(tok)) {
        Err(Cancelled) => assert_true(true),
        _ => assert_true(false),
    }
}

test "with_rate_limit sleeps using fake_clock when tokens run out" {
    let clk = fake_clock(0)
    let client = new_client({
        transport: mock_transport((req) => Ok(ok_response(200, "ok"))),
        clock: clk.now,
        sleep: clk.sleep,
    }) |> with_rate_limit({ rps: 2, burst: 2 })

    let _ = unwrap(send(client, get("https://example.com/1")))
    let _ = unwrap(send(client, get("https://example.com/2")))
    assert_eq(len(clk.sleeps()), 0)
    let _ = unwrap(send(client, get("https://example.com/3")))
    assert_eq(clk.sleeps(), [500])
}

test "with_circuit_breaker transitions closed -> open -> half_open -> closed" {
    let clk = fake_clock(0)
    let seq = sequence_transport([
        Ok(ok_response(500, "err1")),
        Ok(ok_response(500, "err2")),
        Ok(ok_response(200, "recovered")),
    ])
    let client = new_client({ transport: seq, clock: clk.now, sleep: clk.sleep })
        |> with_circuit_breaker({ failure_threshold: 2, reset_ms: 1000 })

    assert_eq(unwrap(send(client, get("https://api.example.com/a"))).status, 500)
    assert_eq(unwrap(send(client, get("https://api.example.com/a"))).status, 500)
    match send(client, get("https://api.example.com/a")) {
        Err(CircuitOpen(host)) => assert_eq(host, "api.example.com"),
        _ => assert_true(false),
    }
    clk.advance(1000)
    assert_eq(unwrap(send(client, get("https://api.example.com/a"))).status, 200)
}

test "with_cache supports TTL, ETag 304, and SQLite backing store" {
    let clk = fake_clock(0)
    let mem = memory_cache()
    let rec = recording_transport(sequence_transport([
        Ok(ok_response(200, "v1", #{ "etag": "\"e1\"", "cache-control": "max-age=5" })),
        Ok(ok_response(304, "")),
    ]))
    let client = new_client({ transport: rec.transport, clock: clk.now, sleep: clk.sleep })
        |> with_cache(mem)

    assert_eq(unwrap(send(client, get("https://example.com/r"))).body, "v1")
    assert_eq(unwrap(send(client, get("https://example.com/r"))).body, "v1")
    assert_eq(rec.count(), 1)

    clk.advance(6000)
    let revalidated = unwrap(send(client, get("https://example.com/r")))
    assert_eq(revalidated.body, "v1")
    assert_eq(rec.count(), 2)
    assert_eq(rec.requests()[1].headers["if-none-match"], "\"e1\"")

    let conn = unwrap(db.open(":memory:"))
    let sql_store = sqlite_cache(conn)
    let rec2 = recording_transport(sequence_transport([
        Ok(ok_response(200, "cached-sql", #{ "cache-control": "max-age=60" })),
    ]))
    let c2 = new_client({ transport: rec2.transport, clock: clk.now, sleep: clk.sleep })
        |> with_cache(sql_store)
    assert_eq(unwrap(send(c2, get("https://example.com/s"))).body, "cached-sql")
    assert_eq(unwrap(send(c2, get("https://example.com/s"))).body, "cached-sql")
    assert_eq(rec2.count(), 1)
}

test "with_auth_refresh retries once on 401 and with_logging records metrics" {
    let logs = cell([])
    let rec = recording_transport(sequence_transport([
        Ok(ok_response(401, "expired")),
        Ok(ok_response(200, "secret")),
    ]))
    let client = new_client({ transport: rec.transport })
        |> with_logging((entry) => cell.update(logs, (xs) => xs + [entry]))
        |> with_auth_refresh(() => Ok("fresh-token"))

    let resp = unwrap(send(client, get("https://example.com/me")))
    assert_eq(resp.body, "secret")
    assert_eq(rec.requests()[1].bearer, "fresh-token")
    assert_eq(len(cell.get(logs)), 1)
}

test "regression: per-host circuit breaker, Cancelled ignored, 304 TTL refresh, no-cache, persisted auth, empty sequence" {
    let clk = fake_clock(0)
    let breaker_t = mock_transport((req) => {
        if str.contains(req.url, "bad.example") => Ok(ok_response(500, "boom"))
        else => Ok(ok_response(200, "ok"))
    })
    let bc = new_client({ transport: breaker_t, clock: clk.now, sleep: clk.sleep })
        |> with_circuit_breaker({ failure_threshold: 2, reset_ms: 1000 })
    assert_eq(unwrap(send(bc, get("https://bad.example/1"))).status, 500)
    assert_eq(unwrap(send(bc, get("https://bad.example/2"))).status, 500)
    match send(bc, get("https://bad.example/3")) {
        Err(CircuitOpen(h)) => assert_eq(h, "bad.example"),
        _ => assert_true(false),
    }
    assert_eq(unwrap(send(bc, get("https://good.example/1"))).status, 200)

    let tok = cancel.token()
    cancel.set(tok)
    let cancel_bc = new_client({ transport: breaker_t, clock: clk.now, sleep: clk.sleep })
        |> with_circuit_breaker({ failure_threshold: 1, reset_ms: 1000 })
    assert_true(is_err(send(cancel_bc, get("https://c.example/1") |> with_cancel(tok))))
    assert_eq(unwrap(send(cancel_bc, get("https://c.example/2"))).status, 200)

    let mem = memory_cache()
    let c_rec = recording_transport(sequence_transport([
        Ok(ok_response(200, "body-v1", #{ "etag": "\"e1\"", "cache-control": "max-age=5" })),
        Ok(ok_response(304, "", #{ "cache-control": "max-age=10" })),
    ]))
    let cc = new_client({ transport: c_rec.transport, clock: clk.now, sleep: clk.sleep }) |> with_cache(mem)
    assert_eq(unwrap(send(cc, get("https://cache.example/item"))).body, "body-v1")
    clk.advance(6000)
    assert_eq(unwrap(send(cc, get("https://cache.example/item"))).body, "body-v1")
    assert_eq(c_rec.count(), 2)
    clk.advance(5000)
    assert_eq(unwrap(send(cc, get("https://cache.example/item"))).body, "body-v1")
    assert_eq(c_rec.count(), 2)
    assert_true(is_no_cache("public, no-cache"))
    assert_true(!is_no_store("no-store-extra"))

    let conn = unwrap(db.open(":memory:"))
    let sql_store = sqlite_cache(conn)
    sql_store.put("k", #{ "status": 200, "body": "x", "headers": #{ "Content-Type": "text/plain" }, "etag": (), "last_modified": (), "expires_at": () })
    assert_eq(typeof((sql_store.get)("k").headers), "Map")

    let auth_rec = recording_transport(sequence_transport([
        Ok(ok_response(401, "expired")),
        Ok(ok_response(200, "ok1")),
        Ok(ok_response(200, "ok2")),
    ]))
    let ac = new_client({ transport: auth_rec.transport }) |> with_auth_refresh(() => Ok("new-tok"))
    let _ = unwrap(send(ac, get("https://auth.example/1") |> with_header("Authorization", "Bearer old")))
    let _ = unwrap(send(ac, get("https://auth.example/2")))
    assert_eq(auth_rec.requests()[1].bearer, "new-tok")
    assert_true(!map_has_key(auth_rec.requests()[1].headers, "authorization"))
    assert_eq(auth_rec.requests()[2].bearer, "new-tok")

    let empty_t = sequence_transport([])
    match empty_t(get("https://example.com")) {
        Err(NetworkError(_)) => assert_true(true),
        _ => assert_true(false),
    }
}

test "a cancelled probe leaves the breaker ready to probe again" {
    let clk = fake_clock(0)
    let client = new_client({
        transport: sequence_transport([Ok(ok_response(500, "down")), Err(Cancelled), Ok(ok_response(200, "up"))]),
        clock: clk.now,
        sleep: clk.sleep,
    }) |> with_circuit_breaker({ failure_threshold: 1, reset_ms: 1000 })
    let _ = send(client, get("https://api.example.com/a"))
    clk.advance(1000)
    assert_true(is_err(send(client, get("https://api.example.com/a"))))
    assert_eq(unwrap(send(client, get("https://api.example.com/a"))).body, "up")
}

test "a Retry-After longer than max_ms returns the response" {
    let clk = fake_clock(0)
    let client = new_client({
        transport: mock_transport((req) => Ok(ok_response(429, "later", #{ "retry-after": "3600" }))),
        clock: clk.now,
        sleep: clk.sleep,
    }) |> with_retry({ max_ms: 5000 })
    assert_eq(unwrap(send(client, get("https://example.com/a"))).status, 429)
    assert_eq(clk.sleeps(), [])
}

test "the cache keeps callers, headers and byte responses apart" {
    let rec = recording_transport(mock_transport((req) =>
        Ok(ok_response(200, if req.bytes => bytes.from_string("raw") else => `for ${req.bearer}`, #{ "cache-control": "max-age=60" }))))
    let conn = unwrap(db.open(":memory:"))
    for store in [memory_cache(), sqlite_cache(conn)] {
        rec.clear()
        let client = new_client({ transport: rec.transport }) |> with_cache(store)
        let req = get("https://example.com/me")
        assert_eq(unwrap(send(client, req |> with_bearer("ada"))).body, "for ada")
        assert_eq(unwrap(send(client, req |> with_bearer("bob"))).body, "for bob")
        assert_eq(unwrap(send(client, req |> with_bearer("ada"))).body, "for ada")
        assert_eq(rec.count(), 2)
        assert_eq(unwrap(send(client, req |> with_bearer("ada") |> with_bytes_response)).body, bytes.from_string("raw"))
        assert_eq(unwrap(send(client, req |> with_bearer("ada") |> with_bytes_response)).body, bytes.from_string("raw"))
        let _ = send(client, req |> with_header("x-api-key", "k1"))
        let before = rec.count()
        let _ = send(client, req |> with_header("x-api-key", "k2"))
        assert_eq(rec.count(), before + 1)
    }
}

test "one client works on many threads" {
    let client = new_client({ transport: mock_transport((req) => Ok(ok_response(200, req.url, #{ "cache-control": "max-age=60" }))) })
        |> with_cache(memory_cache())
        |> with_circuit_breaker()
        |> with_rate_limit({ rps: 1000, burst: 100 })
        |> with_auth_refresh(() => Ok("t"))
    let workers = map(range(0, 8), (i) => spawn {
        map(range(0, 5), (k) => (unwrap(send(client, get(`https://example.com/${k}`)))).body)
    })
    for w in workers { assert_eq(len(unwrap(task.join(w))), 5) }
}
