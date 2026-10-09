///|
fn dependency_strings(report : @analysis.Analysis) -> Array[String] {
  report.dependencies.map(dependency => {
    let kind = match dependency.kind {
      @analysis.StaticPath(path) => "path:" + path
      @analysis.WholeScope => "whole"
      @analysis.DynamicPath => "dynamic"
    }
    dependency.scope_id.to_string() + ":" + kind + "@" + dependency.pointer
  })
}

///|
test "root paths preserve JSONLogic keys and deduplicate repeated references" {
  let report = @analysis.check({
    "and": [
      { ">": [{ "var": "customer.age" }, 18] },
      { "==": [{ "var": "customer.tier" }, "vip"] },
      { "var": "customer.age" },
    ],
  })
  assert_eq(report.root_paths(), ["customer.age", "customer.tier"])
  assert_eq(report.operations.map(operation => operation.name), [
    "and", ">", "var", "==", "var", "var",
  ])
  assert_eq(report.scopes.length(), 1)
  assert_eq(report.scopes[0].kind, @analysis.Root)
  assert_false(report.has_dynamic_paths())
}

///|
test "all if branches and short circuit operands are checked without evaluation" {
  let rule : Json = {
    "if": [
      true,
      { "or": [true, { "var": "unreachable.or" }] },
      { "and": [false, { "var": "unreachable.and" }] },
      { "var": "then" },
      { "var": "else" },
    ],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), [
    "unreachable.or", "unreachable.and", "then", "else",
  ])
  assert_eq(@logic.apply(rule, {}), true)
}

///|
test "unknown operators in unreachable branches produce escaped JSON Pointers" {
  let rule : Json = { "or": [true, { "bad/op~": [{ "var": "also_seen" }] }] }
  let report = @analysis.analyze(rule)
  assert_false(report.is_valid())
  assert_eq(report.diagnostics.length(), 1)
  assert_eq(report.diagnostics[0].code, @analysis.UnknownOperation)
  assert_eq(report.diagnostics[0].pointer, "/or/1/bad~1op~0")
  assert_eq(report.root_paths(), ["also_seen"])
  // The evaluator never reaches the unknown branch; static checking still does.
  assert_eq(@logic.apply(rule, {}), true)
  try {
    let _ = @analysis.check(rule)
    fail("expected static rejection")
  } catch {
    @analysis.InvalidRule(path, _) => assert_eq(path, "/or/1/bad~1op~0")
    _ => fail("unexpected error")
  }
}

///|
test "arrays execute contained rules but multi key and empty objects are opaque" {
  let rule : Json = [
    { "var": "executed" },
    { "a": { "bad": [] }, "b": { "var": "opaque" } },
    {},
  ]
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["executed"])
  assert_eq(report.operations.length(), 1)
  assert_eq(report.nodes_used, 9)
}

///|
test "map and filter body fields remain local while source fields stay root" {
  let rule : Json = {
    "map": [
      { "filter": [{ "var": "orders" }, { ">": [{ "var": "price" }, 10] }] },
      { "var": "sku" },
    ],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["orders"])
  assert_eq(report.scopes.length(), 3)
  assert_eq(report.scopes[1].kind, @analysis.Element)
  assert_eq(report.scopes[1].parent_id, Some(0))
  assert_eq(report.scopes[1].source_pointer, "/map/0/filter/0")
  assert_eq(report.scopes[2].kind, @analysis.Element)
  assert_eq(report.scopes[2].parent_id, Some(0))
  assert_eq(report.scopes[2].source_pointer, "/map/0")
  assert_eq(dependency_strings(report), [
    "0:path:orders@/map/0/filter/0/var", "1:path:price@/map/0/filter/1/>/0/var",
    "2:path:sku@/map/1/var",
  ])
}

///|
test "nested element scopes preserve their source and parent scope" {
  let rule : Json = {
    "map": [
      { "var": "departments" },
      { "filter": [{ "var": "members" }, { "var": "active" }] },
    ],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["departments"])
  assert_eq(report.scopes[2].parent_id, Some(1))
  assert_eq(report.scopes[2].source_pointer, "/map/1/filter/0")
  assert_eq(report.scopes[2].body_pointer, "/map/1/filter/1")
  assert_eq(dependency_strings(report), [
    "0:path:departments@/map/0/var", "1:path:members@/map/1/filter/0/var", "2:path:active@/map/1/filter/1/var",
  ])
}

///|
test "all some and none use element scope even when input is empty" {
  for op in ["all", "some", "none"] {
    let rule = Json::object(Map([(op, Json::array([[], { "var": "local" }]))]))
    let report = @analysis.check(rule)
    assert_eq(report.root_paths(), [])
    assert_eq(report.scopes[1].kind, @analysis.Element)
    assert_eq(report.dependencies[0].scope_id, 1)
    assert_eq(report.dependencies[0].kind, @analysis.StaticPath("local"))
    assert_eq(report.operations[1].scope_id, 1)
  }
}

///|
test "reduce current accumulator and initial value use distinct scopes" {
  let rule : Json = {
    "reduce": [
      { "var": "orders" },
      { "+": [{ "var": "current.price" }, { "var": "accumulator" }] },
      { "var": "initial_total" },
    ],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["orders", "initial_total"])
  assert_eq(report.scopes[1].kind, @analysis.Reduction)
  assert_eq(dependency_strings(report), [
    "0:path:orders@/reduce/0/var", "1:path:current.price@/reduce/1/+/0/var", "1:path:accumulator@/reduce/1/+/1/var",
    "0:path:initial_total@/reduce/2/var",
  ])
}

///|
test "a reduce nested in map initializes from outer element data" {
  let rule : Json = {
    "map": [
      { "var": "groups" },
      {
        "reduce": [
          { "var": "scores" },
          { "+": [{ "var": "current" }, { "var": "accumulator" }] },
          { "var": "bonus" },
        ],
      },
    ],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["groups"])
  assert_eq(report.scopes[2].kind, @analysis.Reduction)
  assert_eq(report.scopes[2].parent_id, Some(1))
  assert_eq(report.dependencies.last().unwrap().scope_id, 1)
  assert_eq(
    report.dependencies.last().unwrap().kind,
    @analysis.StaticPath("bonus"),
  )
}

///|
test "nested collection inside reduce uses reduction source and element body" {
  let report = @analysis.check({
    "reduce": [
      { "var": "groups" },
      { "map": [{ "var": "current.members" }, { "var": "name" }] },
      [],
    ],
  })
  assert_eq(report.root_paths(), ["groups"])
  assert_eq(report.scopes[2].parent_id, Some(1))
  assert_eq(report.scopes[2].kind, @analysis.Element)
  assert_eq(report.dependencies[1].scope_id, 1)
  assert_eq(
    report.dependencies[1].kind,
    @analysis.StaticPath("current.members"),
  )
  assert_eq(report.dependencies[2].scope_id, 2)
  assert_eq(report.dependencies[2].kind, @analysis.StaticPath("name"))
}

///|
test "whole scope dependencies cover null empty string and no var arguments" {
  let report = @analysis.check([
    { "var": null },
    { "var": "" },
    { "var": [] },
    { "map": [[1], { "var": "" }] },
    { "reduce": [[1], { "var": null }] },
  ])
  assert_eq(report.root_paths(), [])
  assert_eq(report.dependencies.length(), 5)
  for dependency in report.dependencies {
    assert_eq(dependency.kind, @analysis.WholeScope)
  }
  assert_eq(report.dependencies[3].scope_id, 1)
  assert_eq(report.dependencies[4].scope_id, 2)
}

///|
test "computed keys preserve dynamic uncertainty and key-expression dependencies" {
  let report = @analysis.check({
    "var": [
      { "cat": ["profile.", { "var": "selected_key" }] },
      { "var": "fallback" },
    ],
  })
  assert_true(report.has_dynamic_paths())
  assert_eq(report.root_paths(), ["selected_key", "fallback"])
  assert_eq(dependency_strings(report), [
    "0:path:selected_key@/var/0/cat/1/var", "0:path:fallback@/var/1/var", "0:dynamic@/var/0",
  ])
}

///|
test "literal non string var keys use the core coercion and array key semantics" {
  let report = @analysis.check([
    { "var": 0 },
    { "var": false },
    { "var": [["a", "b"]] },
    { "var": [[]] },
    { "var": { "a": 1, "b": 2 } },
  ])
  assert_eq(report.root_paths(), ["0", "false", "a,b", "", "[object Object]"])
  assert_false(report.has_dynamic_paths())
  // Empty array is a key coerced to "", not the special literal "" whole-data form.
  assert_eq(
    @logic.apply({ "var": [[]] }, { "": "empty-key", "a": 1 }),
    "empty-key",
  )
}

///|
test "missing accepts direct keys first array keys and computed key arrays" {
  let report = @analysis.check([
    { "missing": ["a", "b"] },
    { "missing": [["c", "d"], { "var": "eager_extra" }] },
    { "missing": { "if": [true, ["x"], ["y"]] } },
  ])
  assert_eq(report.root_paths(), ["a", "b", "eager_extra", "c", "d"])
  assert_true(report.has_dynamic_paths())
  assert_eq(report.dependencies.last().unwrap().pointer, "/2/missing")
}

///|
test "missing_some literal array keys include dynamic keys and minimum dependencies" {
  let report = @analysis.check({
    "missing_some": [
      { "var": "required_count" },
      ["email", { "var": "chosen_field" }],
    ],
  })
  assert_eq(report.root_paths(), ["required_count", "chosen_field", "email"])
  assert_true(report.has_dynamic_paths())
  assert_eq(report.dependencies.last().unwrap().pointer, "/missing_some/1/1")
}

///|
test "missing_some rejects definite non arrays but permits computed arrays" {
  let invalid_keys : Array[Json] = ["email", null, 42, { "a": 1, "b": 2 }]
  for keys in invalid_keys {
    let report = @analysis.analyze({ "missing_some": [1, keys] })
    assert_eq(report.diagnostics.length(), 1)
    assert_eq(report.diagnostics[0].pointer, "/missing_some/1")
    assert_eq(report.diagnostics[0].code, @analysis.InvalidStructure)
  }
  let report = @analysis.check({
    "missing_some": [1, { "merge": [["email"], ["phone"]] }],
  })
  assert_true(report.has_dynamic_paths())
  assert_eq(
    @logic.apply({ "missing_some": [1, { "merge": [["email"], ["phone"]] }] }, {}),
    ["email", "phone"],
  )
}

///|
test "every builtin and accepted zero argument form is recognized" {
  let zero = ["var", "if", "?:", "+", "cat", "merge", "missing"]
  for op in zero {
    let rule = Json::object(Map([(op, Json::array([]))]))
    assert_true(@analysis.check(rule).is_valid())
    let _ = @logic.apply(rule, {})
  }
  let rules : Array[Json] = [
    { "!": [false] },
    { "!!": [true] },
    { "*": [2] },
    { "-": [2] },
    { "min": [1] },
    { "max": [1] },
    { "substr": ["abc"] },
    { "log": [1] },
    { "and": [true] },
    { "or": [false] },
    { "==": [1, 1] },
    { "!=": [1, 2] },
    { "===": [1, 1] },
    { "!==": [1, 2] },
    { ">": [2, 1] },
    { ">=": [2, 1] },
    { "<": [1, 2] },
    { "<=": [1, 2] },
    { "/": [2, 1] },
    { "%": [2, 1] },
    { "in": [1, [1]] },
    { "map": [[], 1] },
    { "filter": [[], 1] },
    { "all": [[], 1] },
    { "some": [[], 1] },
    { "none": [[], 1] },
    { "reduce": [[], 1] },
    { "missing_some": [1, []] },
  ]
  for rule in rules {
    assert_true(@analysis.check(rule).is_valid())
    let _ = @logic.apply(rule, {})
  }
}

///|
test "missing minimum arities are rejected without imposing maximum arities" {
  let minimum_one = [
    "!", "!!", "*", "-", "min", "max", "substr", "log", "and", "or",
  ]
  let minimum_two = [
    "==", "!=", "===", "!==", ">", ">=", "<", "<=", "/", "%", "in", "map", "filter",
    "all", "some", "none", "reduce", "missing_some",
  ]
  for op in minimum_one {
    let report = @analysis.analyze(Json::object(Map([(op, Json::array([]))])))
    assert_false(report.is_valid())
    assert_eq(report.diagnostics[0].code, @analysis.MissingArgument(0))
  }
  for op in minimum_two {
    let report = @analysis.analyze(Json::object(Map([(op, Json::array([1]))])))
    assert_false(report.is_valid())
    assert_eq(report.diagnostics[0].code, @analysis.MissingArgument(1))
  }
  let report = @analysis.check({
    "!": [false, { "var": "extra_but_evaluated" }],
  })
  assert_eq(report.root_paths(), ["extra_but_evaluated"])
}

///|
test "collection ignored extra arguments do not become fake dependencies" {
  let rule : Json = {
    "map": [[], { "var": "local" }, { "unknown": { "var": "ignored" } }],
  }
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), [])
  assert_eq(report.operations.map(operation => operation.name), ["map", "var"])
  assert_eq(@logic.apply(rule, {}), [])
  // Ignored syntax is still bounded as JSON input.
  assert_eq(report.nodes_used, 8)
}

///|
test "static analysis does not execute math logs or infer a success proof" {
  let report = @analysis.check({ "log": [{ "/": [1, 0] }] })
  assert_true(report.is_valid())
  assert_eq(report.operations.map(operation => operation.name), ["log", "/"])
  try {
    let _ = @logic.apply({ "/": [1, 0] }, {})
    fail("runtime must reject non-finite result")
  } catch {
    @logic.NonFiniteNumber(_) => ()
    _ => fail("wrong runtime error")
  }
}

///|
test "input budgets count every JSON node with exact escaped locations" {
  let rule : Json = { "==": [{ "var": "age" }, 18] }
  assert_eq(@analysis.check(rule, max_nodes=5, max_depth=3).nodes_used, 5)
  try {
    let _ = @analysis.analyze(rule, max_nodes=4)
    fail("node limit expected")
  } catch {
    @analysis.LimitExceeded(path) => assert_eq(path, "/==/1")
    _ => fail("wrong error")
  }
  try {
    let _ = @analysis.analyze(rule, max_depth=2)
    fail("depth limit expected")
  } catch {
    @analysis.LimitExceeded(path) => assert_eq(path, "/==/0/var")
    _ => fail("wrong error")
  }
  for config in [(0, 1), (1, 0), (1, 257)] {
    try {
      let _ = @analysis.analyze(null, max_nodes=config.0, max_depth=config.1)
      fail("invalid configuration expected")
    } catch {
      @analysis.InvalidInput(path, _) => assert_eq(path, "")
      _ => fail("wrong error")
    }
  }
}

///|
test "budget validation traverses opaque literals and unused arguments" {
  try {
    let _ = @analysis.analyze({ "a/b~": [[[1]]], "other": 2 }, max_depth=2)
    fail("literal depth limit expected")
  } catch {
    @analysis.LimitExceeded(path) => assert_eq(path, "/a~1b~0/0/0")
    _ => fail("wrong error")
  }
  try {
    let _ = @analysis.analyze({ "map": [[], 1, [[[1]]]] }, max_depth=3)
    fail("unused input depth limit expected")
  } catch {
    @analysis.LimitExceeded(path) => assert_eq(path, "/map/2/0/0")
    _ => fail("wrong error")
  }
}

///|
test "non finite inputs are rejected even inside opaque literal objects" {
  for number in [@double.infinity, @double.neg_infinity, @double.not_a_number] {
    try {
      let _ = @analysis.analyze({ "a/b~": Json::number(number), "other": 1 })
      fail("finite input expected")
    } catch {
      @analysis.InvalidInput(path, _) => assert_eq(path, "/a~1b~0")
      _ => fail("wrong error")
    }
  }
}

///|
test "Unicode field keys and data strings including NUL remain valid" {
  let rule = @json.parse("{\"var\":\"月🌙/键~\\u0000\"}")
  let report = @analysis.check(rule)
  assert_eq(report.root_paths(), ["月🌙/键~\u{0}"])
  assert_eq(report.dependencies[0].pointer, "/var")
}
