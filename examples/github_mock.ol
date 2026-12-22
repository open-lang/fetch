use codec { t_record, t_int, t_string }
use index {
    api, ep_get, call_endpoint,
    new_client, with_retry, with_cache, memory_cache,
    sequence_transport, fake_clock, ok_response, json_response,
}

let REPO_SCHEMA = t_record({ name: t_string(), stars: t_int() })

@api
let GITHUB = {
    base_url: "https://api.github.com",
    endpoints: {
        get_repo: ep_get("/repos/{owner}/{repo}", { response: REPO_SCHEMA }),
    },
}

let clk = fake_clock(0)
let transport = sequence_transport([
    Ok(ok_response(503, "busy")),
    Ok(json_response(200, #{ "name": "olang", "stars": 420 }, #{ "cache-control": "max-age=60" })),
])

let client = new_client({ transport: transport, clock: clk.now, sleep: clk.sleep })
    |> with_retry({ max_retries: 2, base_ms: 100 })
    |> with_cache(memory_cache())

let repo = unwrap(github_get_repo(client, { owner: "open-lang", repo: "olang" }))
println(`Fetched ${repo.name} (${repo.stars} stars) after sleeps=${show(clk.sleeps())}`)
let cached = unwrap(github_get_repo(client, { owner: "open-lang", repo: "olang" }))
println(`Cached  ${cached.name} (${cached.stars} stars)`)
