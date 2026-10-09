///|
/// A named rule evaluated against the shared input record.
pub(all) struct Rule {
  id : String
  rule : Json
}

///|
/// Request errors stop the batch before any rule runs.
pub(all) suberror BatchError {
  InvalidRequest(String, String)
}

///|
/// Failed evaluations reserve their whole assigned allowance, because the core
/// evaluator does not expose the number of steps consumed on an exception.
pub(all) enum Outcome {
  Success(@logic.Evaluation)
  Failure(@logic.LogicError)
  BatchLimitExceeded
}

///|
pub(all) struct ItemResult {
  id : String
  outcome : Outcome
  budget_charged : Int
}

///|
pub(all) struct Report {
  results : Array[ItemResult]
  steps_charged : Int
  successful : Int
  failed : Int
}

///|
priv struct InputBudget {
  mut nodes : Int
  mut string_units : Int
  max_depth : Int
}

///|
fn pointer(path : String, key : String) -> String {
  path + "/" + key.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
}

///|
fn count_string(
  text : String,
  budget : InputBudget,
  path : String,
) -> Unit raise BatchError {
  if text.length() > budget.string_units {
    raise InvalidRequest(path, "aggregate string size limit exceeded")
  }
  budget.string_units -= text.length()
  let mut index = 0
  while index < text.length() {
    let unit = text[index]
    if unit >= 0xD800 && unit <= 0xDBFF {
      if index + 1 >= text.length() ||
        text[index + 1] < 0xDC00 ||
        text[index + 1] > 0xDFFF {
        raise InvalidRequest(path, "unpaired UTF-16 surrogate")
      }
      index += 2
    } else {
      if unit >= 0xDC00 && unit <= 0xDFFF {
        raise InvalidRequest(path, "unpaired UTF-16 surrogate")
      }
      index += 1
    }
  }
}

///|
fn validate_size(
  value : Json,
  budget : InputBudget,
  depth : Int,
  path : String,
) -> Unit raise BatchError {
  if budget.nodes <= 0 || depth > budget.max_depth {
    raise InvalidRequest(path, "aggregate node or depth limit exceeded")
  }
  budget.nodes -= 1
  match value {
    Number(number, ..) =>
      if number.is_nan() || number.is_inf() {
        raise InvalidRequest(path, "non-finite input number")
      }
    String(text) => count_string(text, budget, path)
    Array(values) =>
      for index, item in values {
        validate_size(item, budget, depth + 1, pointer(path, index.to_string()))
      }
    Object(values) =>
      for key, item in values {
        count_string(key, budget, path)
        validate_size(item, budget, depth + 1, pointer(path, key))
      }
    _ => ()
  }
}

///|
/// Execute every named rule, preserving order and individual errors.
///
/// Successful rules charge actual core steps (including rule/data validation).
/// A failing rule charges its entire granted allowance, which is the smaller
/// of max_steps_per_rule and the remaining total budget. Once exhausted, later
/// entries are returned as BatchLimitExceeded without executing their rules.
/// Input limits cover data once plus every rule and every ID before execution.
/// Non-finite numbers and malformed UTF-16 are rejected even for empty batches.
pub fn execute(
  rules : Array[Rule],
  data : Json,
  max_rules? : Int = 1000,
  max_steps_per_rule? : Int = 100000,
  max_total_steps? : Int = 1000000,
  max_input_nodes? : Int = 100000,
  max_input_string_units? : Int = 2097152,
  max_depth? : Int = 128,
) -> Report raise BatchError {
  if max_rules < 1 ||
    max_rules > 10000 ||
    max_steps_per_rule < 1 ||
    max_total_steps < 1 ||
    max_input_nodes < 1 ||
    max_input_string_units < 1 ||
    max_depth < 1 ||
    max_depth > 256 {
    raise InvalidRequest(
      "", "budgets must be positive; max_rules <= 10000 and max_depth <= 256",
    )
  }
  if rules.length() > max_rules {
    raise InvalidRequest("/rules", "rule count limit exceeded")
  }
  let budget : InputBudget = {
    nodes: max_input_nodes,
    string_units: max_input_string_units,
    max_depth,
  }
  validate_size(data, budget, 0, "/data")
  let ids : Map[String, Bool] = Map([])
  for index, item in rules {
    let path = "/rules/" + index.to_string()
    if item.id.is_empty() || item.id.length() > 256 {
      raise InvalidRequest(
        path + "/id",
        "rule ID must contain 1 to 256 UTF-16 code units",
      )
    }
    if ids.contains(item.id) {
      raise InvalidRequest(path + "/id", "duplicate rule ID")
    }
    ids.set(item.id, true)
    count_string(item.id, budget, path + "/id")
    validate_size(item.rule, budget, 0, path + "/rule")
  }
  let results : Array[ItemResult] = []
  let mut remaining = max_total_steps
  let mut successful = 0
  let mut failed = 0
  for item in rules {
    if remaining == 0 {
      results.push({
        id: item.id,
        outcome: BatchLimitExceeded,
        budget_charged: 0,
      })
      failed += 1
      continue
    }
    let allowance = if max_steps_per_rule < remaining {
      max_steps_per_rule
    } else {
      remaining
    }
    let outcome = @logic.evaluate(
      item.rule,
      data,
      max_steps=allowance,
      max_depth~,
    ) catch {
      error => {
        remaining -= allowance
        failed += 1
        results.push({
          id: item.id,
          outcome: Failure(error),
          budget_charged: allowance,
        })
        continue
      }
    }
    remaining -= outcome.steps_used
    successful += 1
    results.push({
      id: item.id,
      outcome: Success(outcome),
      budget_charged: outcome.steps_used,
    })
  }
  { results, steps_charged: max_total_steps - remaining, successful, failed, }
}

///|
fn error_json(error : @logic.LogicError) -> Json {
  match error {
    @logic.InvalidRule(path, message) =>
      { "kind": "InvalidRule", "path": path, "message": message }
    @logic.LimitExceeded(path) =>
      { "kind": "LimitExceeded", "path": path, "message": error.to_string() }
    @logic.NonFiniteNumber(path) =>
      { "kind": "NonFiniteNumber", "path": path, "message": error.to_string() }
    @logic.InvalidInput(message) =>
      { "kind": "InvalidInput", "path": "", "message": message }
  }
}

///|
/// A machine-readable report. Failed items explicitly mark actual steps unknown.
pub fn Report::to_json(self : Report) -> Json {
  let entries : Array[Json] = []
  for item in self.results {
    let entry : Json = match item.outcome {
      Success(result) =>
        {
          "id": item.id,
          "ok": true,
          "value": result.value,
          "logs": result.logs,
          "steps_used": result.steps_used,
          "budget_charged": item.budget_charged,
        }
      Failure(error) =>
        {
          "id": item.id,
          "ok": false,
          "error": error_json(error),
          "steps_used": null,
          "budget_charged": item.budget_charged,
        }
      BatchLimitExceeded =>
        {
          "id": item.id,
          "ok": false,
          "error": {
            "kind": "BatchLimitExceeded",
            "path": "",
            "message": "total batch step budget exhausted",
          },
          "steps_used": 0,
          "budget_charged": 0,
        }
    }
    entries.push(entry)
  }
  {
    "results": entries,
    "steps_charged": self.steps_charged,
    "successful": self.successful,
    "failed": self.failed,
  }
}

///|
pub fn BatchError::to_json(self : BatchError) -> Json {
  let InvalidRequest(path, message) = self
  { "kind": "InvalidRequest", "path": path, "message": message }
}

///|
pub fn BatchError::to_string(self : BatchError) -> String {
  let InvalidRequest(path, message) = self
  "invalid batch at " + path + ": " + message
}
