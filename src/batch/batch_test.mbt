///|
test "named rules preserve order values logs and actual success charges" {
  let report = @batch.execute(
    [
      @batch.Rule::{ id: "constant", rule: 7, },
      @batch.Rule::{ id: "log", rule: { "log": 9 }, },
      @batch.Rule::{ id: "var", rule: { "var": "name" }, },
    ],
    { "name": "Ada" },
  )
  assert_eq(report.successful, 3)
  assert_eq(report.failed, 0)
  assert_eq(report.results.map(item => item.id), ["constant", "log", "var"])
  let mut charged = 0
  for item in report.results {
    match item.outcome {
      @batch.Success(result) => {
        assert_eq(item.budget_charged, result.steps_used)
        charged += result.steps_used
      }
      _ => fail("expected success")
    }
  }
  assert_eq(charged, report.steps_charged)
  match report.results[1].outcome {
    @batch.Success(result) => {
      assert_eq(result.value, 9)
      assert_eq(result.logs, [9])
    }
    _ => fail("expected log result")
  }
  match report.results[2].outcome {
    @batch.Success(result) => {
      assert_eq(result.value, "Ada")
      assert_eq(result.logs, [])
    }
    _ => fail("expected var result")
  }
}

///|
test "failed rule charges reserved allowance and later rules still execute" {
  let report = @batch.execute(
    [
      @batch.Rule::{ id: "before", rule: 1, },
      @batch.Rule::{ id: "bad", rule: { "unknown": [] }, },
      @batch.Rule::{ id: "after", rule: 2, },
    ],
    {},
    max_steps_per_rule=10,
    max_total_steps=16,
  )
  assert_eq(report.successful, 2)
  assert_eq(report.failed, 1)
  assert_eq(report.steps_charged, 16)
  assert_eq(report.results[1].budget_charged, 10)
  match report.results[1].outcome {
    @batch.Failure(@logic.InvalidRule(path, _)) => assert_eq(path, "")
    _ => fail("expected structured rule error")
  }
  match report.results[2].outcome {
    @batch.Success(result) => assert_eq(result.value, 2)
    _ => fail("later rule did not run")
  }
}

///|
test "total budget exhaustion returns entries for all remaining rules" {
  let report = @batch.execute(
    [
      @batch.Rule::{ id: "before", rule: 1, },
      @batch.Rule::{ id: "bad", rule: { "unknown": [] }, },
      @batch.Rule::{ id: "after", rule: 2, },
    ],
    {},
    max_steps_per_rule=10,
    max_total_steps=13,
  )
  assert_eq(report.steps_charged, 13)
  assert_eq(report.results.length(), 3)
  assert_eq(report.successful, 1)
  assert_eq(report.failed, 2)
  match report.results[2].outcome {
    @batch.BatchLimitExceeded => assert_eq(report.results[2].budget_charged, 0)
    _ => fail("expected unexecuted batch-limit entry")
  }
}

///|
test "repeated failing rules cannot bypass cumulative budget" {
  let report = @batch.execute(
    [
      @batch.Rule::{ id: "a", rule: 1, },
      @batch.Rule::{ id: "b", rule: 1, },
      @batch.Rule::{ id: "c", rule: 1, },
      @batch.Rule::{ id: "d", rule: 1, },
    ],
    {},
    max_steps_per_rule=2,
    max_total_steps=5,
  )
  assert_eq(report.steps_charged, 5)
  assert_eq(report.results.map(item => item.budget_charged), [2, 2, 1, 0])
  assert_eq(report.successful, 0)
  for index in 0..<3 {
    match report.results[index].outcome {
      @batch.Failure(@logic.LimitExceeded(_)) => ()
      _ => fail("expected rule allowance limit")
    }
  }
  match report.results[3].outcome {
    @batch.BatchLimitExceeded => ()
    _ => fail("exhausted batch still evaluated rule")
  }
}

///|
test "exact single-rule and total step boundary is allowed" {
  let report = @batch.execute(
    [@batch.Rule::{ id: "a", rule: 1, }],
    {},
    max_steps_per_rule=3,
    max_total_steps=3,
  )
  assert_eq(report.steps_charged, 3)
  assert_eq(report.successful, 1)
}

///|
test "duplicate IDs reject the complete request before evaluation" {
  try {
    let _ = @batch.execute(
      [
        @batch.Rule::{ id: "a", rule: { "log": 1 }, },
        @batch.Rule::{ id: "a", rule: 2, },
      ],
      {},
    )
    fail("expected duplicate ID failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/1/id")
    _ => fail("unexpected error kind")
  }
}

///|
test "empty and oversized IDs are rejected" {
  for id in ["", "x".repeat(257)] {
    try {
      let _ = @batch.execute([@batch.Rule::{ id, rule: 1, }], {})
      fail("expected ID failure")
    } catch {
      @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/0/id")
      _ => fail("unexpected error kind")
    }
  }
}

///|
test "rule count is bounded independently of step budget" {
  try {
    let _ = @batch.execute(
      [@batch.Rule::{ id: "a", rule: 1, }, @batch.Rule::{ id: "b", rule: 2, }],
      {},
      max_rules=1,
    )
    fail("expected rule count failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules")
    _ => fail("unexpected error kind")
  }
}

///|
test "aggregate node allowance counts shared data once and every rule" {
  let rules = [
    @batch.Rule::{ id: "a", rule: 1, },
    @batch.Rule::{ id: "b", rule: 2, },
  ]
  assert_eq(@batch.execute(rules, {}, max_input_nodes=3).successful, 2)
  try {
    let _ = @batch.execute(rules, {}, max_input_nodes=2)
    fail("expected aggregate node failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/1/rule")
    _ => fail("unexpected error kind")
  }
}

///|
test "aggregate string allowance includes IDs keys and string values" {
  let rules = [@batch.Rule::{ id: "a", rule: 1, }]
  assert_eq(
    @batch.execute(rules, { "k": "xy" }, max_input_string_units=4).successful,
    1,
  )
  try {
    let _ = @batch.execute(rules, { "k": "xy" }, max_input_string_units=3)
    fail("expected aggregate string failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/0/id")
    _ => fail("unexpected error kind")
  }
}

///|
test "size failures have escaped JSON pointers" {
  try {
    let _ = @batch.execute([], { "a/~": 1 }, max_input_nodes=1)
    fail("expected data node failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/data/a~1~0")
    _ => fail("unexpected error kind")
  }
}

///|
test "depth limit is enforced before rules run" {
  try {
    let _ = @batch.execute(
      [@batch.Rule::{ id: "a", rule: 1, }],
      [[0]],
      max_depth=1,
    )
    fail("expected data depth failure")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/data/0/0")
    _ => fail("unexpected error kind")
  }
}

///|
test "empty batches return a complete zero-cost report" {
  let report = @batch.execute([], {})
  assert_eq(report.to_json(), {
    "results": [],
    "steps_charged": 0,
    "successful": 0,
    "failed": 0,
  })
}

///|
test "invalid budget configurations are request errors" {
  let rules = [@batch.Rule::{ id: "a", rule: 1, }]
  let attempts : Array[() -> @batch.Report raise @batch.BatchError] = [
    () => @batch.execute(rules, {}, max_rules=0),
    () => @batch.execute(rules, {}, max_rules=10001),
    () => @batch.execute(rules, {}, max_steps_per_rule=0),
    () => @batch.execute(rules, {}, max_total_steps=0),
    () => @batch.execute(rules, {}, max_input_nodes=0),
    () => @batch.execute(rules, {}, max_input_string_units=0),
    () => @batch.execute(rules, {}, max_depth=0),
    () => @batch.execute(rules, {}, max_depth=257),
  ]
  for attempt in attempts {
    try {
      let _ = attempt()
      fail("expected invalid budget")
    } catch {
      @batch.InvalidRequest(path, _) => assert_eq(path, "")
      _ => fail("unexpected error kind")
    }
  }
}

///|
test "report preserves core nonfinite error kind and path" {
  let report = @batch.execute(
    [@batch.Rule::{ id: "division", rule: { "/": [1, 0] }, }],
    {},
    max_steps_per_rule=20,
  )
  match report.results[0].outcome {
    @batch.Failure(@logic.NonFiniteNumber(path)) => assert_eq(path, "")
    _ => fail("expected nonfinite result")
  }
  assert_eq(report.results[0].budget_charged, 20)
  assert_eq(report.to_json(), {
    "results": [
      {
        "id": "division",
        "ok": false,
        "error": {
          "kind": "NonFiniteNumber",
          "path": "",
          "message": "non-finite result at ",
        },
        "steps_used": null,
        "budget_charged": 20,
      },
    ],
    "steps_charged": 20,
    "successful": 0,
    "failed": 1,
  })
}

///|
test "unpaired rule IDs are rejected before producing JSON reports" {
  let id = String::from_array([(0xD800).unsafe_to_char()])
  try {
    let _ = @batch.execute([@batch.Rule::{ id, rule: 1, }], {})
    fail("expected malformed ID")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/0/id")
    _ => fail("unexpected error kind")
  }
  assert_eq(
    @batch.execute([@batch.Rule::{ id: "🌙", rule: 1, }], {}).successful,
    1,
  )
}

///|
test "even an empty batch rejects non-finite data and malformed strings" {
  for
    value in [
      Json::number(1.0 / 0.0),
      String::from_array([(0xDC00).unsafe_to_char()]).to_json(),
    ] {
    try {
      let _ = @batch.execute([], value)
      fail("expected malformed shared data")
    } catch {
      @batch.InvalidRequest(path, _) => assert_eq(path, "/data")
      _ => fail("unexpected error kind")
    }
  }
}

///|
test "malformed object keys are checked across every rule" {
  let key = String::from_array([(0xDC00).unsafe_to_char()])
  let object : Map[String, Json] = Map([(key, 1)])
  try {
    let _ = @batch.execute(
      [@batch.Rule::{ id: "a", rule: object.to_json(), }],
      {},
    )
    fail("expected malformed rule key")
  } catch {
    @batch.InvalidRequest(path, _) => assert_eq(path, "/rules/0/rule")
    _ => fail("unexpected error kind")
  }
}
