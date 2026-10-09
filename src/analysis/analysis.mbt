///|
/// Scope ids are indexes into Analysis.scopes. Collection source expressions
/// and reduce initial values use the parent scope, while bodies use a new scope.
pub(all) enum ScopeKind {
  Root
  Element
  Reduction
} derive(Eq, Debug)

///|
pub extend ScopeKind with Eq::{equal, not_equal}

///|
pub extend ScopeKind with Debug::{to_repr}

///|
pub(all) struct Scope {
  id : Int
  kind : ScopeKind
  parent_id : Int?
  source_pointer : String
  body_pointer : String
}

///|
/// Paths are JSONLogic dotted data paths, not JSON Pointers. A reduction path
/// such as current.price or accumulator.total is relative to that reduction.
pub(all) enum DependencyKind {
  StaticPath(String)
  WholeScope
  DynamicPath
} derive(Eq, Debug)

///|
pub extend DependencyKind with Eq::{equal, not_equal}

///|
pub extend DependencyKind with Debug::{to_repr}

///|
pub(all) struct Dependency {
  scope_id : Int
  kind : DependencyKind
  pointer : String
  operation : String
}

///|
pub(all) struct Operation {
  name : String
  pointer : String
  scope_id : Int
}

///|
pub(all) enum DiagnosticCode {
  UnknownOperation
  MissingArgument(Int)
  InvalidStructure
} derive(Eq, Debug)

///|
pub extend DiagnosticCode with Eq::{equal, not_equal}

///|
pub extend DiagnosticCode with Debug::{to_repr}

///|
pub(all) struct Diagnostic {
  code : DiagnosticCode
  pointer : String
  message : String
}

///|
/// A syntactic report: validity does not prove data types or successful
/// execution. Operations/dependencies include every executable branch, even
/// one that evaluation would short circuit. Literal object contents are opaque.
pub(all) struct Analysis {
  scopes : Array[Scope]
  operations : Array[Operation]
  dependencies : Array[Dependency]
  diagnostics : Array[Diagnostic]
  nodes_used : Int
}

///|
pub(all) suberror AnalysisError {
  InvalidInput(String, String)
  LimitExceeded(String)
  InvalidRule(String, String)
}

///|
pub fn AnalysisError::to_string(self : AnalysisError) -> String {
  match self {
    InvalidInput(path, reason) =>
      "invalid analysis input at " + path + ": " + reason
    LimitExceeded(path) => "analysis input limit exceeded at " + path
    InvalidRule(path, reason) => "invalid rule at " + path + ": " + reason
  }
}

///|
pub fn Analysis::is_valid(self : Analysis) -> Bool {
  self.diagnostics.is_empty()
}

///|
/// Unique static paths read from root data. Inspect dependencies as well:
/// dynamic paths and whole-scope reads cannot be represented by this list.
pub fn Analysis::root_paths(self : Analysis) -> Array[String] {
  let paths : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  for dependency in self.dependencies {
    if dependency.scope_id == 0 {
      match dependency.kind {
        StaticPath(path) =>
          if !seen.contains(path) {
            seen.set(path, true)
            paths.push(path)
          }
        _ => ()
      }
    }
  }
  paths
}

///|
pub fn Analysis::has_dynamic_paths(self : Analysis) -> Bool {
  self.dependencies.any(dependency => dependency.kind == DynamicPath)
}

///|
priv struct InputBudget {
  mut remaining : Int
  max_depth : Int
}

///|
fn pointer(path : String, key : String) -> String {
  path + "/" + key.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
}

///|
fn valid_unicode(text : String) -> Bool {
  let mut i = 0
  while i < text.length() {
    let unit = text[i]
    if unit >= 0xD800 && unit <= 0xDBFF {
      if i + 1 >= text.length() || text[i + 1] < 0xDC00 || text[i + 1] > 0xDFFF {
        return false
      }
      i += 2
    } else {
      if unit >= 0xDC00 && unit <= 0xDFFF {
        return false
      }
      i += 1
    }
  }
  true
}

///|
// Bound and validate the complete input, including opaque literals, extra
// arguments and unreachable branches. No rule is executed by the analyzer.
fn validate_input(
  value : Json,
  budget : InputBudget,
  depth : Int,
  path : String,
) -> Unit raise AnalysisError {
  if depth > budget.max_depth || budget.remaining <= 0 {
    raise LimitExceeded(path)
  }
  budget.remaining -= 1
  match value {
    Number(n, ..) =>
      if n.is_nan() || n.is_inf() {
        raise InvalidInput(path, "non-finite number")
      }
    String(text) =>
      if !valid_unicode(text) {
        raise InvalidInput(path, "unpaired UTF-16 surrogate")
      }
    Array(items) =>
      for i, item in items {
        validate_input(item, budget, depth + 1, pointer(path, i.to_string()))
      }
    Object(fields) =>
      for key, item in fields {
        let child_path = pointer(path, key)
        if !valid_unicode(key) {
          raise InvalidInput(
            child_path, "object key contains an unpaired UTF-16 surrogate",
          )
        }
        validate_input(item, budget, depth + 1, child_path)
      }
    _ => ()
  }
}

///|
/// Analyze builtin JSONLogic syntax and scoped data dependencies. Budgets count
/// complete JSON input nodes, independently of evaluation steps.
pub fn analyze(
  rule : Json,
  max_nodes? : Int = 100000,
  max_depth? : Int = 128,
) -> Analysis raise AnalysisError {
  if max_nodes <= 0 || max_depth < 1 || max_depth > 256 {
    raise InvalidInput(
      "", "max_nodes must be positive and max_depth must be between 1 and 256",
    )
  }
  let budget = { remaining: max_nodes, max_depth, }
  validate_input(rule, budget, 0, "")
  let report : Analysis = {
    scopes: [
      {
        id: 0,
        kind: Root,
        parent_id: None,
        source_pointer: "",
        body_pointer: "",
      },
    ],
    operations: [],
    dependencies: [],
    diagnostics: [],
    nodes_used: max_nodes - budget.remaining,
  }
  walk(rule, "", 0, report)
  report
}

///|
/// Reject the first unknown builtin/definite structural failure, returning the
/// full report for valid syntax. This is not a type checker or a sandbox gate.
pub fn check(
  rule : Json,
  max_nodes? : Int = 100000,
  max_depth? : Int = 128,
) -> Analysis raise AnalysisError {
  let report = analyze(rule, max_nodes~, max_depth~)
  if !report.diagnostics.is_empty() {
    let first = report.diagnostics[0]
    raise InvalidRule(first.pointer, first.message)
  }
  report
}

///|
fn diagnostic(
  report : Analysis,
  code : DiagnosticCode,
  path : String,
  message : String,
) -> Unit {
  report.diagnostics.push({ code, pointer: path, message, })
}

///|
// Only minimum arities enforced by src/eval.mbt are rejected. Extra eager
// operands are evaluated by the core and may therefore have dependencies.
fn minimum_arguments(op : String) -> Int? {
  match op {
    "var" | "if" | "?:" | "+" | "cat" | "merge" | "missing" => Some(0)
    "!" | "!!" | "*" | "-" | "min" | "max" | "substr" | "log" | "and" | "or" =>
      Some(1)
    "=="
    | "!="
    | "==="
    | "!=="
    | ">"
    | ">="
    | "<"
    | "<="
    | "/"
    | "%"
    | "in"
    | "map"
    | "filter"
    | "all"
    | "some"
    | "none"
    | "reduce"
    | "missing_some" => Some(2)
    _ => None
  }
}

///|
// Known literal values have no executable rule objects anywhere in an array.
// Objects with zero or multiple keys are opaque constants, matching the core.
fn literal_value(rule : Json) -> Json? {
  match rule {
    Object(fields) => if fields.length() == 1 { None } else { Some(rule) }
    Array(items) => {
      for item in items {
        if literal_value(item) is None {
          return None
        }
      }
      Some(rule)
    }
    _ => Some(rule)
  }
}

///|
// The coercion used by read_var for literal keys, without executing expressions.
fn literal_key(value : Json) -> String {
  match value {
    Null => "null"
    True => "true"
    False => "false"
    Number(n, ..) => if n == 0.0 { "0" } else { n.to_string() }
    String(text) => text
    Array(items) =>
      items
      .map(item => if item == Json::null() { "" } else { literal_key(item) })
      .join(",")
    Object(_) => "[object Object]"
  }
}

///|
fn add_key_dependency(
  expression : Json,
  path : String,
  op : String,
  scope_id : Int,
  report : Analysis,
) -> Unit {
  let kind = match literal_value(expression) {
    Some(Null) | Some(String("")) => WholeScope
    Some(value) => StaticPath(literal_key(value))
    None => DynamicPath
  }
  report.dependencies.push({ scope_id, kind, pointer: path, operation: op, })
}

///|
fn add_dynamic(
  path : String,
  op : String,
  scope_id : Int,
  report : Analysis,
) -> Unit {
  report.dependencies.push({
    scope_id,
    kind: DynamicPath,
    pointer: path,
    operation: op,
  })
}

///|
fn argument_path(raw : Json, op_path : String, index : Int) -> String {
  match raw {
    Array(_) => pointer(op_path, index.to_string())
    _ => op_path
  }
}

///|
fn missing_dependencies(
  op : String,
  values : Array[Json],
  raw : Json,
  op_path : String,
  scope_id : Int,
  report : Analysis,
) -> Unit {
  if op == "missing_some" {
    if values.length() < 2 {
      return
    }
    let path = argument_path(raw, op_path, 1)
    match values[1] {
      Array(keys) =>
        for i, key in keys {
          add_key_dependency(
            key,
            pointer(path, i.to_string()),
            op,
            scope_id,
            report,
          )
        }
      other =>
        match literal_value(other) {
          Some(_) =>
            diagnostic(
              report,
              InvalidStructure,
              path,
              "missing_some requires an array of keys",
            )
          None => add_dynamic(path, op, scope_id, report)
        }
    }
    return
  }
  if values.is_empty() {
    return
  }
  let first_path = argument_path(raw, op_path, 0)
  match values[0] {
    Array(keys) =>
      for i, key in keys {
        add_key_dependency(
          key,
          pointer(first_path, i.to_string()),
          op,
          scope_id,
          report,
        )
      }
    _ =>
      // A computed first operand could produce an array of keys. Keep that
      // uncertainty instead of inventing field names from its rule syntax.
      for i, value in values {
        add_key_dependency(
          value,
          argument_path(raw, op_path, i),
          op,
          scope_id,
          report,
        )
      }
  }
}

///|
fn walk(rule : Json, path : String, scope_id : Int, report : Analysis) -> Unit {
  let (op, raw) = match rule {
    Array(items) => {
      for i, item in items {
        walk(item, pointer(path, i.to_string()), scope_id, report)
      }
      return
    }
    Object(fields) => {
      if fields.length() != 1 {
        return
      }
      let key = fields.keys().to_array()[0]
      (key, fields[key])
    }
    _ => return
  }
  let values = match raw {
    Array(items) => items
    _ => [raw]
  }
  let op_path = pointer(path, op)
  report.operations.push({ name: op, pointer: op_path, scope_id, })
  match minimum_arguments(op) {
    None => {
      diagnostic(
        report,
        UnknownOperation,
        op_path,
        "unrecognized operation: " + op,
      )
      // Unknown operators do not establish a builtin scope. Still expose
      // builtin references inside their eagerly evaluated operand syntax.
      for i, value in values {
        walk(value, argument_path(raw, op_path, i), scope_id, report)
      }
      return
    }
    Some(minimum) =>
      if values.length() < minimum {
        diagnostic(
          report,
          MissingArgument(values.length()),
          op_path,
          "missing argument " + values.length().to_string(),
        )
      }
  }
  if op == "map" ||
    op == "filter" ||
    op == "all" ||
    op == "some" ||
    op == "none" ||
    op == "reduce" {
    if values.length() > 0 {
      walk(values[0], argument_path(raw, op_path, 0), scope_id, report)
    }
    if values.length() > 1 {
      let body_pointer = argument_path(raw, op_path, 1)
      let child_id = report.scopes.length()
      report.scopes.push({
        id: child_id,
        kind: if op == "reduce" {
          Reduction
        } else {
          Element
        },
        parent_id: Some(scope_id),
        source_pointer: argument_path(raw, op_path, 0),
        body_pointer,
      })
      walk(values[1], body_pointer, child_id, report)
    }
    if op == "reduce" && values.length() > 2 {
      walk(values[2], argument_path(raw, op_path, 2), scope_id, report)
    }
    // All other operands are ignored by the core's scoped operators.
    return
  }
  // Eager operands, conditional arms and both sides of short-circuit operators
  // are all analyzed, regardless of literal truthiness or runtime data.
  for i, value in values {
    walk(value, argument_path(raw, op_path, i), scope_id, report)
  }
  match op {
    "var" =>
      if values.is_empty() {
        add_key_dependency(Json::null(), op_path, op, scope_id, report)
      } else {
        add_key_dependency(
          values[0],
          argument_path(raw, op_path, 0),
          op,
          scope_id,
          report,
        )
      }
    "missing" | "missing_some" =>
      missing_dependencies(op, values, raw, op_path, scope_id, report)
    _ => ()
  }
}
