<div align="center">
  <h1>BloodJS</h1>

  <h3>Confined JavaScript isolates in pure Blood</h3>

  <p>
    Run untrusted JavaScript in a bounded virtual machine with zero ambient access.
  </p>
</div>

--------

> **BloodJS is a [Blood] fork of [IsoJS].** It rewrites IsoJS's Go engine in Blood and keeps its
> confinement model. It does not yet have IsoJS's sessions, snapshots or host functions, and it follows
> ECMAScript in several places where IsoJS has a dialect of its own. [ARCHITECTURE.md](ARCHITECTURE.md)
> maps each package to its IsoJS counterpart and lists the differences.

**BloodJS** is a confined JavaScript runtime written in Blood. It compiles modern strict-mode
JavaScript to bytecode and executes it inside a self-contained virtual machine with no ambient access
to the filesystem, network, process environment, or timers.

A program reaches the outside world only through the `js.Host` layer you provide: a console line, the
time, and random numbers. The engine package declares `caps: []`, so the Blood compiler rejects any
engine code that tries to provide itself a file, socket, clock, or random source.

Use BloodJS to run code you do not fully trust (from a model, a user, or a plugin) and get back its
result as JSON.

Features:

- **Isolated by Default**: No ambient filesystem, network, process, timers, or code from strings
- **Capability Checked**: The Blood compiler enforces the engine's empty capability list
- **Bounded**: Limit steps, live memory, objects, strings, array length, wall time, and native stack
- **Typed Endings**: Every run returns JSON, a thrown error, a rejected source with its line and column, or the limit that stopped it
- **Broad Standard Library**: ECMAScript built-ins, plus URL, Blob, events, Web Crypto digests and HMAC, and Node's `Buffer`
- **Pure Blood Engine**: No C code and no dependencies in the engine package

## Getting Started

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

`bloodjs FILE` prints what the program logs and then the value it returns. `bloodjs --eval CODE` runs
code from the command line. Both exit with 1 when the program throws, is rejected, or stops at a limit.
**There is no step or time limit unless you set one**, so an endless loop runs until you stop it. Set
limits with `--steps COUNT`, `--memory BYTES` and `--timeout MILLISECONDS`.

### Embedding

The engine is the package `js`. In this workspace, add a member such as `hello` to
`workspace.blood`, and depend on `js` in `hello/package.blood`:

```blood
Package {
    name: "hello"
    entry: "hello.main"
    deps: [Dep { name: "js" }]
    caps: [.Stdio]
}
```

Then run a program in `hello/main.blood`:

```blood
namespace hello

pub fn main() needs { std.sys.Stdio } {
    let limits = js.Limits { steps: .Some(1_000_000), memory: 64 * 1024 * 1024 }
    provide { js.Host.Null } {
        let text = match js.run_source("return [1, 2, 3].map(x => x * 2)", move limits) {
            .Returned(json) => json // [2,4,6]
            .Threw { text, .. } => "Uncaught $text"
            .Rejected { line, column, message } => "$line:$column: $message"
            .Halted(limit) => "stopped at a limit: $limit"
        }
        std.sys.Stdio.write_out("$text\n") ?? ()
    }
}
```

```sh
blood run hello.main
```

`js.Host.Null` gives the program nothing: its console prints nothing, its clock reads zero, and it has no
secure random bytes. `cmd/bloodjs/main.blood` shows a layer backed by the system.

A program is the body of an async function, so it may use `await` and `return` at its top level. One
that ends in an expression returns that value.

## Limits

Set these fields of `js.Limits` for each run:

| Field | Bounds | Default |
| --- | --- | --- |
| `steps` | calls, loops, allocation, and work inside built-ins | none |
| `timeout` | milliseconds on the host's clock | none |
| `memory` | estimated live heap bytes | 1 GiB |
| `objects` | live objects | 2,000,000 |
| `strings` | live strings | 4,000,000 |
| `array` | elements in one array | 10,000,000 |
| `stack` | native stack bytes, no more than the thread has | 8 MiB |

Set `steps` or `timeout` for any program you do not trust. `timeout` reads `js.Host.now_ms`, so it
needs a host whose clock advances.

## Status

BloodJS is in active development, and its API may still change. The compiler, bytecode VM, garbage
collector, standard library, and command line work. There is no interactive REPL, and a program cannot
be suspended and resumed in another process.

## Architecture

The engine is one Blood package at the repository root, divided by directory:

| Path | What it holds |
| --- | --- |
| `engine.blood` | the public API: `js.run_source` and `js.Ending` |
| `syntax/` | lexer, parser, AST, text, and numbers |
| `compile/` | scope resolution and bytecode generation |
| `vm/` | interpreter, `js.Limits`, calls, properties, coroutines, and jobs |
| `heap/` | values, object shapes, and the garbage collector |
| `builtins/` | the standard library |
| `regexp/` | pattern compiler and matcher |
| `unicode/` | character sets, case, normalization, and collation |
| `web/` | URL parsing and host names |
| `cmd/bloodjs/` | the command line, a package of its own |
| `conformance/` | the runner for IsoJS's recorded cases |
| `tools/` | the generator for the Unicode tables |

[ARCHITECTURE.md](ARCHITECTURE.md) explains the design and lists the known gaps.

## Security Model

- **No ambient I/O**: No `fetch`, `fs`, `process`, or timers. Only the `js.Host` layer reaches outside.
- **No dynamic code**: No `eval` or `with`, and `Function` refuses to compile a string. Every program
  runs in strict mode.
- **Fresh machine per run**: Programs can change built-in prototypes, unlike in IsoJS. Each
  `run_source` call starts a new machine, so a change never reaches the next run.
- **Bounded execution**: The machine checks its limits as it runs, and built-ins count their work
  toward them.
- **Copied results**: A result crosses to the host as JSON text, never as a live object.

BloodJS runs inside your process. Add an operating system sandbox if you need a second boundary.

## Language Scope

BloodJS targets modern strict-mode JavaScript: `let`/`const`, destructuring, spread, arrow, async, and
generator functions, classes, `using`, and top-level `await` and `return`. Its built-ins include:

- **ECMAScript**: `Object`, `Array`, `String`, `Number`, `BigInt`, `Symbol`, `Math`, `JSON`, `Date`,
  `RegExp`, `Promise`, `Proxy`, `Reflect`, `Atomics`, `Iterator` helpers, typed arrays, resizable
  `ArrayBuffer`, `DisposableStack`, and strong and weak collections
- **Internationalization**: `Intl.Locale`, `Intl.PluralRules`, `Intl.ListFormat`,
  `Intl.RelativeTimeFormat`, `Intl.DisplayNames`, `Intl.Segmenter`, and `Intl.getCanonicalLocales`
- **Web and Node**: `URL`, `URLSearchParams`, `URLPattern`, `Headers`, `Request`, `Response`, `Blob`,
  `File`, `FormData`, `EventTarget`, `AbortController`, `performance`, `crypto`, `TextEncoder`,
  `TextDecoder`, `ReadableStream`, `WritableStream`, `TransformStream`, `BroadcastChannel`,
  `MessageChannel`, `structuredClone`, `console`, and `Buffer`

BloodJS does not support `export`, private class members, class static blocks, or TypeScript.
`import` finds only names the engine already provides, such as `url` and `buffer`.

## Development

Run these from the repository root:

```sh
blood check
blood lint
blood test                 # --release tests the optimized build
blood test builtins        # one directory
blood test -k URLPattern   # tests whose names match
```

Tests sit beside the code they cover, as `<feature>_tests.blood`.

To compare a built `bloodjs` with the cases IsoJS records, run:

```sh
conformance/run.sh ./bloodjs path/to/isojs/conformance/cases
```

It prints each case in `conformance/passing.txt` that no longer comes out as listed.

## Attribution

BloodJS is a fork of [IsoJS] by [Aperture Robotics] (MIT License), which can be considered a Go port of
[Psychoscript] by Anomaly (MIT License). The confinement model, the engine's structure, and the
conformance cases come from IsoJS.

[Blood]: https://github.com/anomalyco/blood
[IsoJS]: https://github.com/aperturerobotics/IsoJS
[Psychoscript]: https://github.com/anomalyco/psychoscript
[Aperture Robotics]: https://aperture.us
