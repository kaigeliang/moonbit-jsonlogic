///|
fn error_json(error : @logic.LogicError) -> Json {
  let (kind, path, message) = match error {
    @logic.InvalidRule(path, message) => ("invalid_rule", path, message)
    @logic.LimitExceeded(path) =>
      ("limit_exceeded", path, "evaluation budget exceeded")
    @logic.NonFiniteNumber(path) =>
      ("non_finite_number", path, "result is not a finite JSON number")
    @logic.InvalidInput(message) => ("invalid_input", "", message)
  }
  { "ok": false, "error": { "kind": kind, "path": path, "message": message } }
}

///|
fn evaluate_text(
  rule : String,
  data : String,
  options : String,
) -> Json raise @logic.LogicError {
  if rule.length() > 2097152 ||
    data.length() > 2097152 ||
    options.length() > 1024 {
    raise @logic.InvalidInput("JSON document exceeds size limit")
  }
  let rule_value = @json.parse(rule) catch {
    _ => raise @logic.InvalidInput("invalid rule JSON")
  }
  let data_value = @json.parse(data) catch {
    _ => raise @logic.InvalidInput("invalid data JSON")
  }
  let options_value = @json.parse(options) catch {
    _ => raise @logic.InvalidInput("invalid options JSON")
  }
  let fields = match options_value {
    Object(fields) => fields
    _ => raise @logic.InvalidInput("options must be an object")
  }
  for key, _ in fields {
    if key != "maxSteps" && key != "maxDepth" {
      raise @logic.InvalidInput("unknown SDK option: " + key)
    }
  }
  let max_steps = option_int(fields.get("maxSteps"), 100000, "maxSteps")
  let max_depth = option_int(fields.get("maxDepth"), 128, "maxDepth")
  let result = @logic.evaluate(rule_value, data_value, max_steps~, max_depth~)
  {
    "ok": true,
    "value": result.value,
    "logs": result.logs,
    "steps_used": result.steps_used,
  }
}

///|
fn option_int(
  value : Json?,
  default_value : Int,
  name : String,
) -> Int raise @logic.LogicError {
  match value {
    None => default_value
    Some(Number(number, ..)) => {
      if number <= 0.0 || number > 2147483647.0 || number.floor() != number {
        raise @logic.InvalidInput(name + " must be a positive Int32 integer")
      }
      number.to_int()
    }
    _ => raise @logic.InvalidInput(name + " must be a positive Int32 integer")
  }
}

///|
/// A JSON-text ABI shared by JavaScript and Wasm GC hosts. Errors are data.
#export_name("evaluate_json")
pub fn evaluate_json(rule : String, data : String, options : String) -> String {
  let result = evaluate_text(rule, data, options) catch {
    error => error_json(error)
  }
  result.stringify()
}
