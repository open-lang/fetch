//! Composable client middlewares: retry, rate limit, circuit breaker, cache, auth refresh, logging.

use lib.error { FetchError, Cancelled, CircuitOpen, Timeout, NetworkError, InvalidUrl }
use lib.client { Client, use_middleware }
use lib.cache { is_no_store, is_no_cache, parse_max_age }

let IDEMPOTENT_METHODS = ["GET", "HEAD", "PUT", "DELETE", "OPTIONS"]
let DEFAULT_RETRY_STATUSES = [429, 502, 503, 504]

fn host_of(url: String) -> String =
    match http.parse_url(url) {
        Ok(parsed) => parsed.host ?? url,
        Err(_) => url,
    }

fn retry_after_ms(headers: Map) -> Int | () = {
    let raw = map_get(headers, "retry-after")
    if raw == () => return ()
    match str.parse_int(str.trim(to_string(raw))) {
        Ok(secs) => max(0, secs * 1000),
        Err(_) => (),
    }
}

fn should_retry_error(err: FetchError) -> Bool = match err {
    Timeout(_) => true,
    NetworkError(_) => true,
    _ => false,
}

fn deterministic_jitter(attempt_num: Int, base_delay: Int) -> Int =
    if base_delay <= 0 => 0 else => ((attempt_num * 37 + 13) % 100) * base_delay / 400

share fn with_retry(client: Client, opts = {}) -> Client = {
    let max_retries = opts.max_retries ?? 3
    let base_ms = opts.base_ms ?? 200
    let max_ms = opts.max_ms ?? 10000
    let statuses = opts.statuses ?? DEFAULT_RETRY_STATUSES
    let retry_non_idempotent = opts.retry_non_idempotent ?? false
    let mw = (cli, req, next) => {
        let may_retry = retry_non_idempotent || contains(IDEMPOTENT_METHODS, req.method)
        let mut attempt_num = 0
        loop {
            if req.cancel != () && cancel.is_set(req.cancel) => break Err(Cancelled)
            let res = next(req)
            if !may_retry || attempt_num >= max_retries => break res
            match res {
                Ok(resp) => {
                    if !contains(statuses, resp.status) => break res
                    let ra = retry_after_ms(resp.headers)
                    let backoff = min(max_ms, base_ms * (1 << min(attempt_num, 30)))
                    let delay = ra ?? (backoff + deterministic_jitter(attempt_num, backoff))
                    if req.cancel != () && cancel.is_set(req.cancel) => break Err(Cancelled)
                    (cli.sleep)(delay)
                    attempt_num = attempt_num + 1
                },
                Err(err) => {
                    if !should_retry_error(err) => break Err(err)
                    let backoff = min(max_ms, base_ms * (1 << min(attempt_num, 30)))
                    let delay = backoff + deterministic_jitter(attempt_num, backoff)
                    if req.cancel != () && cancel.is_set(req.cancel) => break Err(Cancelled)
                    (cli.sleep)(delay)
                    attempt_num = attempt_num + 1
                },
            }
        }
    }
    use_middleware(client, mw)
}

share fn with_rate_limit(client: Client, opts = {}) -> Client = {
    let rps = max(1, opts.rps ?? 10)
    let burst = max(1, opts.burst ?? rps)
    let state = cell({ tokens: to_float(burst), last_ms: (client.clock)() })
    let mw = (cli, req, next) => {
        let now_ms = (cli.clock)()
        let cur = cell.get(state)
        let elapsed_s = to_float(max(0, now_ms - cur.last_ms)) / 1000.0
        let refilled = min(to_float(burst), cur.tokens + elapsed_s * to_float(rps))
        if refilled >= 1.0 => {
            cell.set(state, { tokens: refilled - 1.0, last_ms: now_ms })
        } else => {
            let need = 1.0 - refilled
            let wait_ms = to_int(math.ceil(need * 1000.0 / to_float(rps)))
            if req.cancel != () && cancel.is_set(req.cancel) => return Err(Cancelled)
            (cli.sleep)(wait_ms)
            cell.set(state, { tokens: 0.0, last_ms: (cli.clock)() })
        }
        next(req)
    }
    use_middleware(client, mw)
}

fn is_breaker_failure(res) -> Bool = match res {
    Err(Cancelled) => false,
    Err(InvalidUrl(_)) => false,
    Err(_) => true,
    Ok(resp) => resp.status >= 500,
}

share fn with_circuit_breaker(client: Client, opts = {}) -> Client = {
    let threshold = max(1, opts.failure_threshold ?? 3)
    let reset_ms = opts.reset_ms ?? 30000
    let states = cell(#{})
    let mw = (cli, req, next) => {
        let host = host_of(req.url)
        let cur = map_get(cell.get(states), host) ?? { mode: "closed", failures: 0, opened_at: 0 }
        let now_ms = (cli.clock)()
        if cur.mode == "open" => {
            if now_ms - cur.opened_at < reset_ms => return Err(CircuitOpen(host))
            cell.update(states, (m) => map_set(m, host, { ...cur, mode: "half_open" }))
        } else if cur.mode == "half_open" => {
            return Err(CircuitOpen(host))
        }
        let res = next(req)
        if is_breaker_failure(res) => {
            let after = map_get(cell.get(states), host) ?? { mode: "closed", failures: 0, opened_at: 0 }
            let fails = after.failures + 1
            if after.mode == "half_open" || fails >= threshold => {
                cell.update(states, (m) => map_set(m, host, { mode: "open", failures: fails, opened_at: (cli.clock)() }))
            } else => {
                cell.update(states, (m) => map_set(m, host, { ...after, failures: fails }))
            }
        } else => {
            match res {
                Err(Cancelled) => {},
                Err(InvalidUrl(_)) => {},
                _ => cell.update(states, (m) => map_set(m, host, { mode: "closed", failures: 0, opened_at: 0 })),
            }
        }
        res
    }
    use_middleware(client, mw)
}

fn headers_as_map(headers) -> Map = {
    let ty = typeof(headers)
    if ty != "Map" && ty != "Object" && ty != "JsonObject" => return #{}
    fold(map_keys(headers), #{}, (acc, k) => map_set(acc, str.to_lower(k), to_string(map_get(headers, k))))
}

fn strip_auth_header(headers: Map) -> Map =
    fold(map_keys(headers), #{}, (acc, k) =>
        if str.to_lower(k) == "authorization" => acc else => map_set(acc, k, map_get(headers, k)))

share fn with_cache(client: Client, store, opts = {}) -> Client = {
    let default_ttl_ms = opts.default_ttl_ms ?? 0
    let mw = (cli, req, next) => {
        if req.method != "GET" => return next(req)
        let req_cc = to_string(map_get(req.headers, "cache-control") ?? "")
        let req_no_cache = is_no_cache(req_cc) || is_no_store(req_cc)
        let req_no_store = is_no_store(req_cc)
        let key = req.url
        let now_ms = (cli.clock)()
        let cached = (store.get)(key)
        if !req_no_cache && cached != () && cached.expires_at != () && now_ms < cached.expires_at => {
            return Ok({
                status: cached.status,
                body: cached.body,
                headers: headers_as_map(cached.headers),
                success: cached.status >= 200 && cached.status < 300,
            })
        }
        let mut outgoing = req
        if cached != () && !req_no_store => {
            if cached.etag != () => {
                outgoing = { ...outgoing, headers: map_set(outgoing.headers, "if-none-match", cached.etag) }
            }
            if cached.last_modified != () => {
                outgoing = { ...outgoing, headers: map_set(outgoing.headers, "if-modified-since", cached.last_modified) }
            }
        }
        let res = next(outgoing)
        match res {
            Ok(resp) => {
                if resp.status == 304 && cached != () => {
                    let merged_headers = map_merge(headers_as_map(cached.headers), headers_as_map(resp.headers))
                    let resp_cc = to_string(map_get(resp.headers, "cache-control") ?? map_get(merged_headers, "cache-control") ?? "")
                    let updated_etag = map_get(resp.headers, "etag") ?? cached.etag
                    let updated_lm = map_get(resp.headers, "last-modified") ?? cached.last_modified
                    if !req_no_store && !is_no_store(resp_cc) => {
                        let max_age_s = parse_max_age(resp_cc)
                        let expires_at = if is_no_cache(resp_cc) => ()
                            else if max_age_s != () => now_ms + max_age_s * 1000
                            else if default_ttl_ms > 0 => now_ms + default_ttl_ms
                            else => ()
                        (store.put)(key, #{
                            "status": cached.status,
                            "body": cached.body,
                            "headers": merged_headers,
                            "etag": updated_etag,
                            "last_modified": updated_lm,
                            "expires_at": expires_at,
                        })
                    }
                    return Ok({
                        status: cached.status,
                        body: cached.body,
                        headers: merged_headers,
                        success: cached.status >= 200 && cached.status < 300,
                    })
                }
                if resp.status == 200 && !req_no_store => {
                    let cc = to_string(map_get(resp.headers, "cache-control") ?? "")
                    if !is_no_store(cc) => {
                        let resp_no_cache = is_no_cache(cc)
                        let max_age_s = parse_max_age(cc)
                        let ttl_ms = if resp_no_cache => 0
                            else if max_age_s != () => max_age_s * 1000
                            else => default_ttl_ms
                        let expires_at = if ttl_ms > 0 => now_ms + ttl_ms else => ()
                        let etag = map_get(resp.headers, "etag")
                        let last_mod = map_get(resp.headers, "last-modified")
                        if expires_at != () || etag != () || last_mod != () => {
                            (store.put)(key, #{
                                "status": resp.status,
                                "body": resp.body,
                                "headers": headers_as_map(resp.headers),
                                "etag": etag,
                                "last_modified": last_mod,
                                "expires_at": expires_at,
                            })
                        }
                    }
                }
                Ok(resp)
            },
            Err(err) => Err(err),
        }
    }
    use_middleware(client, mw)
}

share fn with_auth_refresh(client: Client, refresh_fn) -> Client = {
    let cached_token = cell(())
    let mw = (cli, req, next) => {
        let cur_tok = cell.get(cached_token)
        let first_req = if cur_tok != () && req.bearer == () =>
            { ...req, bearer: cur_tok, headers: strip_auth_header(req.headers) }
        else => req
        let res = next(first_req)
        match res {
            Ok(resp) if resp.status == 401 => match refresh_fn() {
                Ok(new_token) => {
                    cell.set(cached_token, new_token)
                    next({ ...req, bearer: new_token, headers: strip_auth_header(req.headers) })
                },
                Err(_) => Ok(resp),
            },
            _ => res,
        }
    }
    use_middleware(client, mw)
}

share fn with_logging(client: Client, hook) -> Client = {
    let mw = (cli, req, next) => {
        let started = (cli.clock)()
        let res = next(req)
        let elapsed = (cli.clock)() - started
        let status = match res {
            Ok(resp) => resp.status,
            Err(_) => 0,
        }
        hook({ method: req.method, url: req.url, status, duration_ms: elapsed })
        res
    }
    use_middleware(client, mw)
}

share fn with_default_headers(client: Client, extra_headers) -> Client = {
    let mut merged = client.headers
    for k in map_keys(extra_headers) {
        merged = map_set(merged, str.to_lower(k), to_string(map_get(extra_headers, k)))
    }
    { ...client, headers: merged }
}
