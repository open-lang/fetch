use index { build_url, parse_next_link, parse_max_age, is_no_store }

fn next_rand(seed: Int) -> Int =
    (seed * 1103515245 + 12345) % 2147483648

test "fuzz URL building, Link parsing, and Cache-Control helpers" {
    let mut seed = 77
    for i in range(0, 40) {
        seed = next_rand(seed)
        let u = unwrap(build_url("https://api.example.com/", `/items/${i}`, #{ "page": seed % 10, "tag": "a b" }))
        assert_true(str.starts_with(u, `https://api.example.com/items/${i}?`))
        assert_true(str.contains(u, "a%20b"))

        let link = `<https://api.example.com/items/${i}?p=${i + 1}>; rel="next"`
        assert_eq(parse_next_link(link), `https://api.example.com/items/${i}?p=${i + 1}`)

        let age = seed % 3600
        assert_eq(parse_max_age(`public, max-age=${age}`), age)
        assert_eq(is_no_store("private, no-store"), true)
    }
}
