//! Compile-time @api decorator generating typed endpoint callers and a static ep record.

meta fn strip_share(src) = {
    let trimmed = str.trim_start(src)
    if str.starts_with(trimmed, "share ") => (true, str.trim_start(str.substring(trimmed, 6, str.length(trimmed))))
    else => (false, trimmed)
}

meta fn find_field(fields, key) = {
    let hits = filter(fields, (f) => f.name == key)
    if len(hits) == 0 => () else => hits[0].value
}

meta fn check_path_braces(path_text) = {
    let chars = str.chars(path_text)
    let mut in_brace = false
    for ch in chars {
        if ch == "{" => {
            if in_brace => raise(`@api: nested '{' in path '${path_text}'`)
            in_brace = true
        } else if ch == "}" => {
            if !in_brace => raise(`@api: unmatched '}' in path '${path_text}'`)
            in_brace = false
        }
    }
    if in_brace => raise(`@api: unclosed '{' in path '${path_text}'`)
}

meta fn api(decl) = {
    let (is_shared, body_src) = strip_share(decl)
    let parsed = meta.parse(body_src)
    let node = match parsed {
        Ok(nodes) => if len(nodes) > 0 => nodes[0] else => raise("@api: expected a let declaration"),
        Err(err) => raise("@api: " + err),
    }
    if node.kind != "let" => raise("@api: must decorate a `let` declaration")
    if node.value == () || node.value.kind != "object" =>
        raise("@api: value must be a record literal `{ base_url: ..., endpoints: { ... } }`")
    let top_fields = node.value.fields
    let base_node = find_field(top_fields, "base_url")
    if base_node == () || base_node.kind != "str" => raise("@api: missing string field `base_url`")
    let eps_node = find_field(top_fields, "endpoints")
    if eps_node == () || eps_node.kind != "object" => raise("@api: missing record field `endpoints`")
    if len(eps_node.fields) == 0 => raise("@api: `endpoints` cannot be empty")

    let prefix = if is_shared => "share " else => ""
    let var_name = node.name
    let fn_prefix = str.to_lower(var_name)
    let raw_spec_src = str.substring(body_src, node.value.start, node.value.end)

    let mut ep_fields = []
    let mut fn_defs = []
    for f in eps_node.fields {
        let ep_name = f.name
        let call = f.value
        if call.kind != "call" => raise(`@api: endpoint '${ep_name}' must call an ep_* helper`)
        if len(call.args) > 0 && call.args[0].kind == "str" => {
            check_path_braces(call.args[0].value)
        }
        ep_fields = ep_fields + [`${ep_name}: ${meta.lit(ep_name)}`]
        fn_defs = fn_defs + [
            `${prefix}fn ${fn_prefix}_${ep_name}(client, params = #{}) = call_endpoint(client, ${var_name}.base_url, ${var_name}.endpoints.${ep_name}, params)`
        ]
    }

    let ep_record = join(ep_fields, ", ")
    let fns_src = join(fn_defs, "\n")

    `${prefix}let ${var_name} = { ...${raw_spec_src}, ep: { ${ep_record} } }
${fns_src}`
}
