//! Closed FetchError enum and stdlib http error classification.

share type FetchError = enum {
    NetworkError(String),
    Timeout(Int),
    Cancelled,
    HttpStatus(Int, String, Map),
    DecodeError(Any),
    CircuitOpen(String),
    PinMismatch(String),
    InvalidUrl(String),
}

share fn format_fetch_error(error: FetchError) -> String = match error {
    NetworkError(detail) => `network error: ${detail}`,
    Timeout(ms) => `request timed out after ${ms} ms`,
    Cancelled => "request cancelled",
    HttpStatus(status, body, _) => `HTTP ${status}: ${body}`,
    DecodeError(detail) => `decode error: ${show(detail)}`,
    CircuitOpen(host) => `circuit breaker open for ${host}`,
    PinMismatch(detail) => `TLS pin mismatch: ${detail}`,
    InvalidUrl(detail) => `invalid URL: ${detail}`,
}

share fn classify_http_error(message: String, timeout_ms: Int) -> FetchError = {
    let lower = str.to_lower(message)
    if str.contains(lower, "pin_sha256") => PinMismatch(message)
    else if str.contains(lower, "timed out") => Timeout(timeout_ms)
    else if str.contains(lower, "invalid url") || str.contains(lower, "parse url") => InvalidUrl(message)
    else => NetworkError(message)
}
