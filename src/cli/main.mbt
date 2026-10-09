///|
fn request_error(
  path : String,
  message : String,
) -> Unit raise @batch.BatchError {
  raise @batch.InvalidRequest(path, message)
}

///|
fn property(
  value : Json,
  key : String,
  path : String,
) -> Json raise @batch.BatchError {
  match value {
    Object(object) =>
      match object.get(key) {
        Some(item) => item
        None => {
          request_error(path + "/" + key, "missing required property")
          null
        }
      }
    _ => {
      request_error(path, "expected an object")
      null
    }
  }
}

///|
fn integer_option(
  object : Map[String, Json],
  key : String,
  fallback : Int,
) -> Int raise @batch.BatchError {
  match object.get(key) {
    None => fallback
    Some(Number(number, ..)) =>
      if number >= 1.0 && number <= 2147483647.0 && number == number.floor() {
        number.to_int()
      } else {
        request_error("/options/" + key, "expected a positive Int32 integer")
        fallback
      }
    _ => {
      request_error("/options/" + key, "expected a positive Int32 integer")
      fallback
    }
  }
}

///|
fn run(document : Json) -> @batch.Report raise @batch.BatchError {
  let rules = match property(document, "rules", "") {
    Array(items) => items
    _ => {
      request_error("/rules", "expected an array")
      []
    }
  }
  let data = property(document, "data", "")
  let options = match document {
    Object(object) =>
      match object.get("options") {
        None => Map([])
        Some(Object(value)) => value
        _ => {
          request_error("/options", "expected an object")
          Map([])
        }
      }
    _ => Map([])
  }
  let allowed = [
    "max_rules", "max_steps_per_rule", "max_total_steps", "max_input_nodes", "max_input_string_units",
    "max_depth",
  ]
  for key, _ in options {
    if !allowed.contains(key) {
      request_error("/options/" + key, "unknown budget option")
    }
  }
  let named : Array[@batch.Rule] = []
  for index, item in rules {
    let path = "/rules/" + index.to_string()
    let id = match property(item, "id", path) {
      String(text) => text
      _ => {
        request_error(path + "/id", "expected a string")
        ""
      }
    }
    let rule = property(item, "rule", path)
    named.push(@batch.Rule::{ id, rule, })
  }
  @batch.execute(
    named,
    data,
    max_rules=integer_option(options, "max_rules", 1000),
    max_steps_per_rule=integer_option(options, "max_steps_per_rule", 100000),
    max_total_steps=integer_option(options, "max_total_steps", 1000000),
    max_input_nodes=integer_option(options, "max_input_nodes", 100000),
    max_input_string_units=integer_option(
      options, "max_input_string_units", 2097152,
    ),
    max_depth=integer_option(options, "max_depth", 128),
  )
}

///|
fn main {
  let arguments = @env.args()
  if arguments.length() != 2 {
    println(
      (
        {
          "error": {
            "kind": "InvalidRequest",
            "path": "",
            "message": "usage: jsonlogic-batch <request.json>",
          },
        } : Json).stringify(),
    )
    @sys.exit(2)
  }
  // The file is loaded before this limit, but rejected before UTF-8 decoding
  // or JSON parsing. The portable API independently bounds its JSON tree.
  let bytes = @fs.read_file_to_bytes(arguments[1]) catch {
    _ => {
      println(
        (
          {
            "error": {
              "kind": "InvalidRequest",
              "path": "",
              "message": "cannot read request file",
            },
          } : Json).stringify(),
      )
      @sys.exit(2)
      b""
    }
  }
  if bytes.length() > 2097152 {
    println(
      (
        {
          "error": {
            "kind": "InvalidRequest",
            "path": "",
            "message": "request exceeds 2097152-byte JSON text limit",
          },
        } : Json).stringify(),
    )
    @sys.exit(2)
  }
  let text = @utf8.decode(bytes[:]) catch {
    _ => {
      println(
        (
          {
            "error": {
              "kind": "InvalidRequest",
              "path": "",
              "message": "request is not valid UTF-8",
            },
          } : Json).stringify(),
      )
      @sys.exit(2)
      ""
    }
  }
  let document = @json.parse(text) catch {
    _ => {
      println(
        (
          {
            "error": {
              "kind": "InvalidRequest",
              "path": "",
              "message": "invalid request JSON",
            },
          } : Json).stringify(),
      )
      @sys.exit(2)
      null
    }
  }
  let report = run(document) catch {
    error => {
      println(({ "error": error.to_json() } : Json).stringify())
      @sys.exit(2)
      @batch.Report::{
        results: [],
        steps_charged: 0,
        successful: 0,
        failed: 0,
      }
    }
  }
  println(report.to_json().stringify())
  if report.failed > 0 {
    @sys.exit(1)
  }
}
