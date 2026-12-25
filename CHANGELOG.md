# Changelog

## 0.2.0

- Needs olang 1.2.2 or newer.
- The README says where `@api` works in a packaged program: in the main file. It said it never does.

## 0.1.1

- Needs olang 1.2.0 or newer.

## 0.1.0

The first release.

- Requests as values, and responses decoded with a codec.
- Retry with backoff and `Retry-After`, rate limits, a circuit breaker for each host, token refresh, logging and default headers.
- Caches in memory and in SQLite that follow `Cache-Control` and revalidate with an `ETag`.
- Pages by `Link` header or by cursor.
- `@api` writes a function for each endpoint of an API.
- Mock transports and a clock for tests.
