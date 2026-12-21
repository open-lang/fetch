# fetch

Resilient, typed HTTP client and `@api` SDK builder for [olang](https://github.com/open-lang/olang), powered by `codec` and stdlib `http`.

## Quick start

```olang
use codec { t_record, t_int, t_string }
use fetch { api, ep_get, call_endpoint, new_client, with_retry, with_cache, memory_cache }

let REPO = t_record({ name: t_string(), stars: t_int() })

@api
share let GITHUB = {
    base_url: "https://api.github.com",
    endpoints: {
        get_repo: ep_get("/repos/{owner}/{repo}", { response: REPO }),
    },
}

let client = new_client({ timeout_ms: 5000 })
    |> with_retry({ max_retries: 3, base_ms: 200 })
    |> with_cache(memory_cache(), { default_ttl_ms: 60000 })

let repo = unwrap(github_get_repo(client, { owner: "open-lang", repo: "olang" }))
```

## Modules

| Module | Does |
|---|---|
| `lib/error.ol` | Closed `FetchError` enum and HTTP error classification |
| `lib/request.ol` | Immutable request builders, URL assembly, and `codec` response decoders |
| `lib/client.ol` | `Client`, live stdlib `http` transport, middleware runner |
| `lib/mock.ol` | `mock_transport`, `sequence_transport`, `recording_transport`, `fake_clock` |
| `lib/cache.ol` | `memory_cache`, `sqlite_cache`, `Cache-Control` parsers |
| `lib/middleware.ol` | `with_retry`, `with_rate_limit`, `with_circuit_breaker`, `with_cache`, `with_auth_refresh`, `with_logging` |
| `lib/paginate.ol` | RFC 8288 `Link` and cursor pagination helpers |
| `lib/api.ol` | Endpoint spec builders (`ep_get`, `ep_post`, …) and runtime caller |
| `lib/macro.ol` | `@api` decorator validating `{param}` routes and generating callers |

## Development

```bash
otc install
olang check .
olang test
olang examples/github_mock.ol
tools/verify.sh
```

## License

MIT
