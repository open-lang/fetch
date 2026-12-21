//! fetch — resilient, typed HTTP client and @api SDK builder for olang.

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
