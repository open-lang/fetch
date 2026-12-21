//! fetch: an HTTP client with retries, limits, a cache and typed responses.

use lib.macro
share use lib.macro { api }

share use lib.error {
    FetchError,
    NetworkError, Timeout, Cancelled, HttpStatus, DecodeError, CircuitOpen, PinMismatch, InvalidUrl,
    format_fetch_error, classify_http_error,
}
share use lib.request {
    HttpRequest, HttpResponse,
    request, get, post, put, patch, delete, head,
    with_query, with_header, with_headers, with_body, with_json, with_bytes_response,
    with_timeout, with_cancel, with_pin, with_bearer, with_basic,
    build_url, is_absolute_url, is_ok_status, expect_status, expect_ok, decode_text, decode_json,
}
share use lib.client {
    Client, live_transport, new_client, use_middleware, send,
}
share use lib.mock {
    ok_response, json_response, mock_transport, sequence_transport, recording_transport, fake_clock,
}
share use lib.cache { is_no_store, is_no_cache, parse_max_age, memory_cache, sqlite_cache }
share use lib.middleware {
    with_retry, with_rate_limit, with_circuit_breaker, with_cache,
    with_auth_refresh, with_logging, with_default_headers,
}
share use lib.paginate {
    parse_next_link, each_page_link, collect_pages_link,
    each_page_cursor, collect_pages_cursor,
}
share use lib.api {
    ep_spec, ep_get, ep_post, ep_put, ep_patch, ep_delete, call_endpoint,
}
