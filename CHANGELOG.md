# Changelog

## 0.2.1

- Reject Form.io rule accessors and `toJSON` functions before identity checks can invoke them; retain the rejection in hook diagnostics.
- Traverse component layouts (`components`, `columns`, `rows`) without treating literal defaults or metadata as executable components.
- Preserve interactive form submissions when switching JS/Wasm GC backends and running renderer self-checks.
- Produce a relocatable npm tarball with compiled JS/Wasm GC modules, declarations and dependency license notices. Verify offline installation outside the source checkout, both backends against 315 fixtures, package exports and TypeScript consumption; upload the bundle in CI.

The SDK tarball is a local/CI distribution, not an npm registry publication.

## 0.2.0

- Add static rule analysis with JSON Pointers, root/element/reduce scopes, static and dynamic dependencies, all-branch diagnostics and input budgets.
- Add named-rule batch evaluation with ordered results, individual errors, logs, conservative failure charges, aggregate input/step limits and a native JSON CLI.
- Add source-built JS and Wasm GC SDKs with a JSON ABI, strict host-value handling, structured errors, loader APIs and checked TypeScript declarations.
- Integrate actual Form.io conditions, calculated values and validation through compiled MoonBit. Include a local interactive demo, pinned-reference/native replay, and real browser input checks.
- Include the native typed JSONLogic-to-QueryX adapter in the library release; retain the separate PostgreSQL integration suite and constrained filter contract.
- Expand CI to validate new APIs, examples, SDKs, types and browser behavior, retaining compatibility and PostgreSQL checks.

The browser SDK is built from source. Form.io extensions and arbitrary JSONLogic-to-SQL translation are outside the supported contract.

## 0.1.0

- Initial portable JSONLogic evaluation core, examples and four-target compatibility suite.
