# Changelog

## Unreleased

- Runs on the released olang 1.1.3. The first version used field shorthand and slices, which 1.1.3 does not have, and stopped with a parse error.

## 0.1.0

The first release.

- Requests as values, and responses decoded with a codec.
- Retry with backoff and `Retry-After`, rate limits, a circuit breaker for each host, token refresh, logging and default headers.
- Caches in memory and in SQLite that follow `Cache-Control` and revalidate with an `ETag`.
- Pages by `Link` header or by cursor.
- `@api` writes a function for each endpoint of an API.
- Mock transports and a clock for tests.
