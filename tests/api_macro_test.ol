use codec { t_record, t_int, t_string, t_list }
use index {
    api, ep_get, ep_post, call_endpoint,
    new_client, mock_transport, recording_transport, json_response, InvalidUrl, DecodeError,
}

let REPO_SCHEMA = t_record({ name: t_string(), stars: t_int() })
let ISSUE_SCHEMA = t_record({ id: t_int(), title: t_string() })

@api
share let GITHUB = {
    base_url: "https://api.github.com",
    endpoints: {
        get_repo: ep_get("/repos/{owner}/{repo}", { response: REPO_SCHEMA }),
        list_issues: ep_get("/repos/{owner}/{repo}/issues", { response: t_list(ISSUE_SCHEMA) }),
        create_issue: ep_post("/repos/{owner}/{repo}/issues", { response: ISSUE_SCHEMA }),
    },
}

test "@api generates typed callers, ep record, and validates missing path params" {
    let rec = recording_transport(mock_transport((req) => {
        if req.method == "POST" => Ok(json_response(201, #{ "id": 10, "title": "New" }))
        else if str.ends_with(req.url, "/issues") || str.contains(req.url, "/issues?") =>
            Ok(json_response(200, [#{ "id": 1, "title": "Bug" }]))
        else => Ok(json_response(200, #{ "name": "olang", "stars": 100 }))
    }))
    let client = new_client({ transport: rec.transport })

    assert_eq(GITHUB.ep.get_repo, "get_repo")
    let repo = unwrap(github_get_repo(client, { owner: "open-lang", repo: "olang" }))
    assert_eq(repo.name, "olang")
    assert_eq(repo.stars, 100)

    let issues = unwrap(github_list_issues(client, { owner: "open-lang", repo: "olang", query: { state: "open" } }))
    assert_eq(len(issues), 1)
    assert_true(str.contains(rec.requests()[1].url, "state=open"))

    let created = unwrap(github_create_issue(client, { owner: "open-lang", repo: "olang", body: { title: "New" } }))
    assert_eq(created.id, 10)

    match github_get_repo(client, { owner: "open-lang" }) {
        Err(InvalidUrl(msg)) => assert_true(str.contains(msg, "repo")),
        _ => assert_true(false),
    }
}

test "regression: call_endpoint validates query/body codecs and percent-encodes path params" {
    let Q = t_record({ page: t_int({ min: 1 }) })
    let B = t_record({ title: t_string({ min: 2 }) })
    let ep = ep_post("/items/{id}", { query: Q, body: B, response: ISSUE_SCHEMA })
    let rec = recording_transport(mock_transport((req) => Ok(json_response(201, #{ "id": 1, "title": "ok" }))))
    let client = new_client({ transport: rec.transport })

    let _ = unwrap(call_endpoint(client, "https://api.example.com", ep, {
        id: "a/b c",
        query: { page: 2 },
        body: { title: "hello" },
    }))
    assert_true(str.contains(rec.requests()[0].url, "/items/a%2Fb%20c"))
    assert_true(str.contains(rec.requests()[0].url, "page=2"))

    match call_endpoint(client, "https://api.example.com", ep, { id: "1", query: { page: 0 }, body: { title: "ok" } }) {
        Err(DecodeError(_)) => assert_true(true),
        _ => assert_true(false),
    }
    match call_endpoint(client, "https://api.example.com", ep, { id: "1", query: { page: 1 }, body: { title: "x" } }) {
        Err(DecodeError(_)) => assert_true(true),
        _ => assert_true(false),
    }
}
