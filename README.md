<div align="center">
  <h1>BloodJS</h1>

  <h3>Confined JavaScript isolates in pure Blood</h3>

  <p>
    Run untrusted JavaScript in a bounded virtual machine with zero ambient access.
  </p>
</div>

--------

> **BloodJS is a [Blood] rewrite of [Psychoscript] (Rust, TypeScript) and [IsoJS] (Go).** It
> preserves their confinement model in pure Blood and follows ECMAScript across its compiler, VM,
> and standard library. See [ARCHITECTURE.md](ARCHITECTURE.md) for the package map and design notes.

**BloodJS** is a confined JavaScript runtime written in Blood. It compiles modern strict-mode
JavaScript to bytecode and runs it inside a self-contained virtual machine with no ambient access to
the filesystem, network, process environment, or timers.

A script reaches the outside world only through the `js.Host` layer you provide for console output,
time, and random numbers. The engine package declares `caps: []`, so the Blood compiler rejects any
engine code that tries to access a file, socket, clock, or random source.

Use BloodJS to run untrusted code from a model, a user, or a plugin and receive its result as JSON.

Features:

- **Isolated by default.** Scripts have no ambient filesystem, network, process, timers, or dynamic
  code evaluation.
- **Capability checked.** The Blood compiler enforces the engine package's empty `caps: []` list.
- **Bounded.** You can cap execution steps, live memory, objects, strings, array length, wall time,
  and native stack depth.
- **Typed endings.** `js.run_source` returns a `js.Ending`: JSON text, a thrown value, a syntax
  rejection with line and column, or the limit that halted the VM.
- **Broad standard library.** Built-ins cover ECMAScript, `Intl`, URLs, `Blob`, events, Web Crypto
  digests and HMAC, streams, and Node's `Buffer`.
- **Pure Blood engine.** The engine package has no C code and no external dependencies.

## Getting started

You need the `blood` compiler. Run a JavaScript file from the repository root:

```sh
echo 'console.log("hi"); return [1, 2, 3].map(x => x * 2)' > program.js
blood run bloodjs.main -- program.js
# hi
# [2,4,6]
```

Or build an optimized binary:

```sh
blood build bloodjs.main --release --lto=full -o bloodjs
./bloodjs program.js
```

`bloodjs FILE` prints each line the script logs and then its JSON return value when non-null.
`bloodjs --eval CODE` (or `-e CODE`) runs code from the command line. Both exit with status 1 when
the script throws, fails to parse, or hits a limit. **The CLI sets no step or time limit by
default**, so an infinite loop runs until you stop it. Pass `--steps COUNT`, `--memory BYTES`, or
`--timeout MILLISECONDS` to cap a run.

### Embedding

The engine lives in the `js` package. The workspace includes a working example in `examples/hello/`
whose `package.blood` depends on `js`:

```blood
Package {
    name: "hello"
    version: "0.1.0"
    entry: "hello.main"
    deps: [Dep { name: "js" }]
    caps: [.Stdio]
}
```

In `examples/hello/hello.blood`, the program runs a bounded script under `js.Host.Null`:

```blood
namespace hello

/// show writes one line to standard output.
priv fn show(line: str) needs { std.sys.Stdio } {
    std.sys.Stdio.write_out("$line\n") ?? ()
}

/// main runs a bounded script under js.Host.Null and prints the JSON result.
pub fn main() {
    provide { std.sys.Host } {
        let limits = js.Limits {
            steps: .Some(10_000),
            memory: 4 * 1024 * 1024,
        }
        let code = "return [1, 2, 3].map(x => x * 2)"

        // Run untrusted JS with zero ambient capabilities.
        provide { js.Host.Null } {
            match js.run_source(code, move limits) {
                .Returned(json) => show(json)
                .Halted(limit) => show("stopped: $limit")
                .Threw { text, .. } => show(text)
                .Rejected { message, .. } => show(message)
            }
        }
    }
}
```

Run the example from the repository root:

```sh
blood run hello.main
```

`js.Host.Null` discards console output, returns `0.0` for the clock, returns `0.5` for
`Math.random()`, and provides no cryptographic random bytes. See `cmd/bloodjs/main.blood` for a host
layer backed by the operating system.

BloodJS compiles each script as the body of an async function, so scripts can use `await` and
`return` at the top level. A script that ends with an expression statement returns that expression's
value.

## Limits

Configure `js.Limits` for each run:

| Field | Bounds | Default |
| --- | --- | --- |
| `steps` | calls, loops, allocation, and work inside built-ins | none |
| `timeout` | milliseconds on the host's clock | none |
| `memory` | estimated live heap bytes | 1 GiB |
| `objects` | live objects | 2,000,000 |
| `strings` | live strings | 4,000,000 |
| `array` | elements in one array | 10,000,000 |
| `stack` | native stack bytes, capped at the thread stack | 8 MiB |

Set `steps` or `timeout` for any script you do not trust. The VM checks `timeout` against
`js.Host.now_ms`, so wall-time limits require a host layer with an advancing clock.

## Status

BloodJS is in active development, and its public API may still change. The compiler, bytecode VM,
garbage collector, standard library, and `bloodjs` CLI work today. Planned work includes host
functions, persistent sessions, isolate snapshots, private class members, class static blocks, and
broader `Intl` coverage.

## Architecture

The engine is a single Blood package at the repository root, organized by directory:

| Path | Contents |
| --- | --- |
| `engine.blood` | public API (`js.run_source` and `js.Ending`) |
| `syntax/` | lexer, parser, AST, text, and numbers |
| `compile/` | scope resolution and bytecode generation |
| `vm/` | interpreter, `js.Limits`, calls, properties, coroutines, and jobs |
| `heap/` | values, object shapes, and the garbage collector |
| `builtins/` | standard library |
| `regexp/` | pattern compiler and matcher |
| `unicode/` | character sets, case, normalization, and collation |
| `web/` | URL parsing and host names |
| `cmd/bloodjs/` | command-line runner package |
| `examples/hello/` | minimal embedding example |
| `conformance/` | runner for IsoJS's recorded conformance cases |
| `tools/` | generator for the Unicode tables |

See [ARCHITECTURE.md](ARCHITECTURE.md) for design details and known gaps.

## Security model

- **No ambient I/O.** Scripts have no `fetch`, `fs`, `process`, or timers. Only the `js.Host` layer
  communicates outside the VM.
- **No dynamic code.** The engine disables `eval` and `with`, refuses to compile strings passed to
  `Function`, and runs every script in strict mode.
- **Fresh VM per run.** Scripts can modify built-in prototypes, unlike in IsoJS. Because
  `js.run_source` creates a fresh VM on each call, mutations stay within that run.
- **Bounded execution.** The VM checks resource limits as it runs, and built-ins charge their work
  against the same limits.
- **JSON result boundary.** BloodJS serializes the return value to JSON text before returning it to
  the host, rather than exposing live heap objects.

BloodJS runs inside your process. Add an operating system sandbox if you need a second isolation
boundary.

## Language scope

BloodJS targets modern strict-mode JavaScript, including `let` and `const`, destructuring, spread,
arrow, async, and generator functions, classes, `using`, and top-level `await` and `return`.
Built-ins include:

- **ECMAScript.** `Object`, `Array`, `String`, `Number`, `BigInt`, `Symbol`, `Math`, `JSON`, `Date`,
  `RegExp`, `Promise`, `Proxy`, `Reflect`, `Atomics`, `Iterator` helpers, typed arrays, resizable
  `ArrayBuffer`, `DisposableStack`, and strong and weak collections.
- **Internationalization.** `Intl.Locale`, `Intl.PluralRules`, `Intl.ListFormat`,
  `Intl.RelativeTimeFormat`, `Intl.DisplayNames`, `Intl.Segmenter`, and `Intl.getCanonicalLocales`.
- **Web and Node.** `URL`, `URLSearchParams`, `URLPattern`, `Headers`, `Request`, `Response`,
  `Blob`, `File`, `FormData`, `EventTarget`, `AbortController`, `performance`, `crypto`,
  `TextEncoder`, `TextDecoder`, `ReadableStream`, `WritableStream`, `TransformStream`,
  `BroadcastChannel`, `MessageChannel`, `structuredClone`, `console`, and `Buffer`.

BloodJS does not support `export`, private class members, class static blocks, or TypeScript. The
engine resolves `import` statements only against built-in modules such as `url`, `util`, and
`buffer`.

## Development

Run these commands from the repository root:

```sh
blood check
blood lint
blood test                 # --release tests the optimized build
blood test builtins        # one directory
blood test -k URLPattern   # tests whose names match
```

Test files sit beside the code they cover as `<feature>_tests.blood`.

To check a built `bloodjs` binary against IsoJS's conformance cases, run:

```sh
conformance/run.sh ./bloodjs path/to/isojs/conformance/cases
```

The script prints every case in `conformance/passing.txt` whose output changed.

## Attribution

BloodJS is a Blood rewrite of [Psychoscript] by Anomaly (MIT License) and [IsoJS] by
[Aperture Robotics] (MIT License). Its confinement model, package layout, and conformance suite
originate from those projects.

[Blood]: https://github.com/anomalyco/blood
[IsoJS]: https://github.com/aperturerobotics/IsoJS
[Psychoscript]: https://github.com/anomalyco/psychoscript
[Aperture Robotics]: https://aperture.us
