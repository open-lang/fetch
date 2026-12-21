//! Memory and SQLite HTTP caches with Cache-Control parsing.

share fn is_no_store(cache_control: String) -> Bool = {
    for raw in str.split(str.to_lower(cache_control), ",") {
        if str.trim(raw) == "no-store" => return true
    }
    false
}

share fn is_no_cache(cache_control: String) -> Bool = {
    for raw in str.split(str.to_lower(cache_control), ",") {
        let trimmed = str.trim(raw)
        if trimmed == "no-cache" || str.starts_with(trimmed, "no-cache=") => return true
    }
    false
}

share fn parse_max_age(cache_control: String) -> Int | () = {
    let parts = str.split(str.to_lower(cache_control), ",")
    for raw in parts {
        let trimmed = str.trim(raw)
        if str.starts_with(trimmed, "max-age=") => {
            let num_s = str.substring(trimmed, 8, str.length(trimmed))
            return unwrap_or(str.parse_int(str.trim(num_s)), ())
        }
    }
    ()
}

share fn memory_cache() = {
    let store = cell(#{})
    {
        get: (key: String) => map_get(cell.get(store), key),
        put: (key: String, entry) => cell.update(store, (m) => map_set(m, key, entry)),
        delete: (key: String) => cell.update(store, (m) => {
            let mut next = #{}
            for k in map_keys(m) {
                if k != key => { next = map_set(next, k, map_get(m, k)) }
            }
            next
        }),
        clear: () => cell.set(store, #{}),
    }
}

share fn sqlite_cache(conn) = {
    let _ = unwrap(db.execute(conn, "CREATE TABLE IF NOT EXISTS _fetch_cache (key TEXT PRIMARY KEY, status INTEGER NOT NULL, body TEXT NOT NULL, headers TEXT NOT NULL, etag TEXT, last_modified TEXT, expires_at INTEGER)"))
    {
        get: (key: String) => {
            let row = unwrap_or(db.query_one(conn, "SELECT status, body, headers, etag, last_modified, expires_at FROM _fetch_cache WHERE key = ?", [key]), ())
            if row == () => ()
            else => {
                let parsed_hdrs = unwrap_or(json.parse(row.headers), #{})
                let hdrs_map = fold(map_keys(parsed_hdrs), #{}, (acc, k) =>
                    map_set(acc, str.to_lower(k), to_string(map_get(parsed_hdrs, k))))
                #{
                    "status": row.status,
                    "body": row.body,
                    "headers": hdrs_map,
                    "etag": row.etag,
                    "last_modified": row.last_modified,
                    "expires_at": row.expires_at,
                }
            }
        },
        put: (key: String, entry) => {
            let hdrs = unwrap_or(json.stringify(entry.headers ?? #{}), "{}")
            let _ = db.execute(
                conn,
                "INSERT INTO _fetch_cache (key, status, body, headers, etag, last_modified, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(key) DO UPDATE SET status = excluded.status, body = excluded.body, headers = excluded.headers, etag = excluded.etag, last_modified = excluded.last_modified, expires_at = excluded.expires_at",
                [key, entry.status, to_string(entry.body), hdrs, entry.etag, entry.last_modified, entry.expires_at]
            )
            ()
        },
        delete: (key: String) => {
            let _ = db.execute(conn, "DELETE FROM _fetch_cache WHERE key = ?", [key])
            ()
        },
        clear: () => {
            let _ = db.execute(conn, "DELETE FROM _fetch_cache")
            ()
        },
    }
}
