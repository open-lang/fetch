# fetch

An HTTP client for [olang](https://github.com/open-lang/olang), over the
standard `http` module. It adds retries, rate limits, a circuit breaker, a cache
and typed responses, and it can write a function for each endpoint of an API you
describe. The tests of a program that uses it need no network.

```olang
use codec { t_record, t_int, t_string }
use fetch { api, call_endpoint, ep_get, new_client, with_retry, with_cache, memory_cache, with_default_headers }

let REPO = t_record({ full_name: t_string(), stargazers_count: t_int() })

@api
let GITHUB = {
    base_url: "https://api.github.com",
    endpoints: {
        get_repo: ep_get("/repos/{owner}/{repo}", { response: REPO }),
    },
}

let client = new_client({ timeout_ms: 5000 })
    |> with_default_headers(#{ "user-agent": "my-program" })   // GitHub refuses requests without one
    |> with_retry({ max_retries: 3, base_ms: 200 })
    |> with_cache(memory_cache(), { default_ttl_ms: 60000 })

let repo = unwrap(github_get_repo(client, { owner: "open-lang", repo: "olang" }))
println(`${repo.full_name}: ${repo.stargazers_count}`)
```

The functions that `@api` writes call `call_endpoint`, so import it too.

## Install

```bash
otc add open-lang/fetch
otc add open-lang/codec
```

It needs olang 1.2.2 or newer. Its one dependency is
[codec](https://github.com/open-lang/codec), which describes the responses.

## What it has

| module | does |
|---|---|
| `lib/request.ol` | requests as values, URLs, JSON and bytes, decoding a response with a codec |
| `lib/client.ol` | the client, and the transport that uses `http` |
| `lib/middleware.ol` | retry, rate limit, circuit breaker, cache, token refresh, logging, default headers |
| `lib/cache.ol` | caches in memory and in SQLite, and `Cache-Control` |
| `lib/paginate.ol` | pages by `Link` header or by cursor |
| `lib/api.ol`, `lib/macro.ol` | endpoints as data, and `@api`, which writes a function for each |
| `lib/mock.ol` | transports and a clock for tests |
| `lib/error.ol` | the errors and how they read |

A client can be shared between threads. The cache keeps responses apart by URL,
headers and credentials, so one account does not see another's. Paging stops at
a next link that leads to another site, unless you allow it with
`allow_other_origins`.

## Status

Version 0.1. The API can change before 1.0. What is still open is on the
[roadmap](docs/roadmap.md).

A response is read whole before you get it. Event streams and large downloads
in pieces wait for olang's `http` module. `with_retry` reads a `Retry-After` in
seconds and not one that is a date, and `memory_cache` has no size limit.

`@api` does not work yet in a program packaged with `olang build --app` when it
is used in a module the main file imports. olang 1.2.2 does not find the macro
there, and the program stops when it starts. In the main file it works.
Elsewhere, use `call_endpoint`.

## Development

```bash
otc install
tools/verify.sh
```

The second command checks the types, runs the tests and runs the example.

## License

MIT. See [LICENSE](LICENSE).
