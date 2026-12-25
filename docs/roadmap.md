# Roadmap

fetch is an HTTP client for olang. The current version is 0.2.0, and the [changelog](../CHANGELOG.md) says what it has.

## Releases

| Release | Theme | Needs olang | Done when |
|---|---|---|---|
| 0.3, 14 February 2027 | Long-running programs | 1.2.2 | the cache stays within its limit and both forms of `Retry-After` are read |
| 0.4, 31 July 2027 | Streams | 1.4.0 | a caller can read an event stream as it arrives |

## 0.3

| Item | Evidence | Done when |
|---|---|---|
| Read a `Retry-After` that is a date | `with_retry` reads seconds only and falls back to its own wait | both forms set the wait | <!-- FETCH-2 -->
| A size limit for `memory_cache` | it keeps every response until the program ends | it takes a maximum number of entries and drops the least recently used | <!-- FETCH-3 -->

## 0.4

| Item | Evidence | Done when |
|---|---|---|
| Responses that arrive in pieces | a response is read whole, and olang's `http` module has no other form yet | a caller can read a body or an event stream as it arrives, and stop it | <!-- FETCH-4 -->
