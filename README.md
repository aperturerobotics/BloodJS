<div align="center">
  <h1>BloodJS</h1>

  <h3>Confined JavaScript isolates in pure Blood</h3>

  <p>
    Run untrusted JavaScript in a bounded virtual machine with zero ambient access.
  </p>
</div>

--------

> **BloodJS is a [Blood] rewrite of [Psychoscript] (Rust, TypeScript) and [IsoJS] (Go).** It
> preserves their confinement model, sessions, host functions, and snapshots in pure Blood, and
> follows ECMAScript across its compiler, VM, and standard library. See
> [ARCHITECTURE.md](ARCHITECTURE.md) for the package map and design notes.

**BloodJS** is a confined JavaScript runtime written in Blood. It compiles modern strict-mode
JavaScript to bytecode and runs it inside a self-contained virtual machine with no ambient access to
the filesystem, network, process environment, or timers.

A script reaches the outside world only through the `js.Host` layer you provide for console output,
time, random numbers, and the host functions you define. The engine package declares `caps: []`, so
the Blood compiler rejects any engine code that tries to access a file, socket, clock, or random
source.

Use BloodJS to run untrusted code from a model, a user, or a plugin and receive its result as JSON.

Features:

- **Isolated by default.** Scripts have no ambient filesystem, network, process, timers, or dynamic
  code evaluation.
- **Capability checked.** The Blood compiler enforces the engine package's empty `caps: []` list.
- **Bounded.** You can cap execution steps, live memory, objects, strings, array length, wall time,
  and native stack depth.
- **Typed endings.** `js.run_source` and `Session.eval` return a `js.Ending`: JSON text, a thrown
  value, a syntax rejection with line and column, or the limit that halted the VM. A session can also
  answer that it is waiting for your host.
- **Sessions.** Run script after script in one isolate that keeps its variables, functions, and heap.
- **Host functions.** Define named JS functions that route calls into your Blood `js.Host` layer, and
  answer at once or later through a promise.
- **ES modules.** Supply module source from your host, with live bindings, cycles, and `import()`.
- **TypeScript.** Run it without a build step. The parser skips the types and does not check them.
- **Timers and `fetch`.** Turn them on for a session and back them with your own event loop.
- **Snapshots.** Save a session as bytes and restore it later across runs.
- **Ahead-of-time compilation.** Compile typed JavaScript or TypeScript to standalone Blood packages
  and WebAssembly (`wasm32-unknown-unknown --emit cdylib`), falling back to precompiled bytecode for
  dynamic code.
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
`--timeout MILLISECONDS` to cap a run. A file that ends in `.ts`, `.mts`, or `.cts` runs as TypeScript, and
`--typescript` reads any source that way.

### Embedding

The engine lives in the `js` package. Each example is a small package that depends on it, and all of
them run offline:

| Example | Shows |
| --- | --- |
| [`examples/hello`](examples/hello/hello.blood) | one bounded script with no outside access |
| [`examples/session`](examples/session/session.blood) | turns that share state, and snapshots of a session at rest and while it waits |
| [`examples/vfs`](examples/vfs/vfs.blood) | a `vfs` module confined to one folder, which refuses `..` and links that lead out |
| [`examples/socket`](examples/socket/socket.blood) | `fetch` over the host's own sockets to one allowed origin, and the event loop behind it |
| [`examples/effect`](examples/effect/app.ts) | an [Effect](https://effect.website) program with a typed error, a retried fiber and `Schema`, bundled with Bun and run with `bloodjs app.js` |

Run one with `blood run vfs.main`. `examples/check.sh` runs them all and checks what they print.

The `package.blood` of `examples/hello` depends on `js`:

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
                .Waiting => show("waiting for the host")
            }
        }
    }
}
```

Run it from the repository root with `blood run hello.main`.

`js.Host.Null` discards console output, returns `0.0` for the clock, returns `0.5` for
`Math.random()`, and provides no cryptographic random bytes. See `cmd/bloodjs/main.blood` for a host
layer backed by the operating system.

BloodJS compiles each script as the body of an async function, so scripts can use `await` and
`return` at the top level. A script that ends with an expression statement returns that expression's
value.

### Sessions

`js.run_source` starts a new machine each time. A `js.Session` keeps one, so each `eval` sees what the
earlier ones declared:

```blood
let s = js.Session.new()
provide { js.Host.Null } {
    let _ = s.eval("let total = 1; const add = n => { total += n }", js.Limits { steps: .Some(100_000) })
    let _ = s.eval("add(41); total", js.Limits { steps: .Some(100_000) }) // .Returned("42")
}
s.close()
```

- Each `eval` takes its own limits. `steps` and `timeout` start again, while `memory`, `objects` and
  `strings` cover everything the session holds.
- `eval` returns once the program's result has settled and no promise callback is left to run.
- A program may declare a name again. Later programs see the new binding, and functions made earlier keep
  the one they had.
- When a program throws, the session keeps the changes it made but not its new `let`, `const` and class
  bindings. A limit also drops the callbacks still waiting. The session can go on after either.

### Host functions

`Session.define(name, length)` makes a global function. When a program calls it, the engine calls
`js.Host.call` in your layer with the name and the arguments as a JSON array:

```blood
layer Tools: js.Host {
    fn log(_line: str) {}
    fn now_ms() -> f64 { 0.0 }
    fn random() -> f64 { 0.5 }
    fn random_bytes(_n: u64) -> Option<Vec<u8>> { .None }
    fn call(name: str, args: str) -> js.Reply {
        match name {
            "echo" => .Json(args.clone())
            _ => .Throw { name: "TypeError", message: "There is no tool '$name'." }
        }
    }
}
```

After `s.define("echo", 1)`, evaluating `echo("hi")` under `Tools` returns `["hi"]`. Reply with
`.Nothing` for `undefined`, `.Json` for a value, or `.Throw` for an error the program can catch. Only
copies cross in either direction, and an argument that is a promise, a BigInt or a cycle throws. The call
blocks the program until your layer replies. Its time counts toward `timeout`, but the engine cannot
interrupt it, so bound slow work in the layer.

### Async host functions

`Session.define_async(name, length)` makes a function that returns a promise. The engine calls
`js.Host.start` with an id. Reply at once, or start the work and reply `.Later`:

```blood
layer Files: js.Host {
    // log, now_ms, random, random_bytes and call as above
    fn start(id: u64, name: str, args: str) -> js.Reply {
        // Hand (id, name, args) to your event loop here.
        .Later
    }
}
```

The engine never blocks on that work. When the program can go no further, `eval` returns `.Waiting`. Pass
the answers to `Session.resume` as they come, in any order:

```blood
s.define_async("readFile", 1)
provide { Files } {
    let first = s.eval("const text = await readFile('notes.txt'); text.length", js.Limits {}) // .Waiting
    let last = s.resume([(1, .Json("\"hello\""))], js.Limits {}) // .Returned("5")
}
```

- A reply may also be `.Bytes`, which the program gets as a `Uint8Array`. `.Throw` rejects the promise.
- `Session.pending()` lists the ids still unanswered. Some may outlive the program that started them:
  answer those with `resume` too, and it returns `null` once their callbacks have run.
- Each `resume` takes its own limits. The time between calls does not count toward `timeout`. A limit may
  stop it before it takes every reply: give those whose ids are still pending again.
- Calling `eval` while a program waits gives up on that program's result and bindings. What it started
  still goes on.

### Timers and fetch

Both are off by default. `Session.define_timers()` adds `setTimeout` and `clearTimeout`, and
`Session.define_fetch()` adds `fetch`. Your layer backs them, and refuses unless you write these:

| `js.Host` operation | What to do |
| --- | --- |
| `set_timer(id, ms) -> bool` | Set a timer and return `true`. When it is due, call `resume` with `(id, .Nothing)`. |
| `clear_timer(id)` | Cancel it. |
| `fetch(id, request) -> Reply` | Send the `js.HttpRequest` and reply `.Later`. Answer with `.Response(js.HttpResponse)`. |

The program chooses the URL, so check it against what you allow before you connect, and again after each
redirect. It chooses the method too. The engine checks only that it is an HTTP token, so accept only
methods you know. `examples/socket` does both.

### Modules

Your layer supplies the source of ES modules:

```blood
fn resolve(specifier: str, _from: str) -> Option<str> { if specifier == "fs" { .Some("fs") } else { .None } }
fn load(_name: str) -> Option<str> { .Some("export const readFile = path => globalThis.readFile(path)") }
```

`resolve` turns a specifier into the module's full name. `from` is the name of the importing module, or
empty for a program. `load` returns the source for a full name, and the engine loads each name once per
session. When `resolve` returns `.None`, the engine looks among its built-in modules, such as `url`,
`util`, and `buffer`. This works for `js.run_source` too.

Modules support every form of `export` and `import`, including `export * from`, cycles, and top-level
`await`. If one is missing, or lacks an export that another names, none of the modules loaded with it run.
Only a module may export: a program returns its result.

### TypeScript

Source is plain JavaScript unless you ask for TypeScript:

```blood
let end = js.run_source("const add = (a: number, b: number): number => a + b; add(1, 2)", js.Limits { typescript: true })
```

The engine skips the types while it parses. It does not check them, and they cost nothing at run time. Errors
keep the line numbers of your source.

A host module is TypeScript when its full name ends in `.ts`, `.mts`, or `.cts`, and JavaScript when it ends
in `.js`, `.mjs`, or `.cjs`. Any other module is read like the code you run. Mark the types you import
with `import type` or `import { type A }`, because an unmarked name must be a value the module exports.

BloodJS accepts only syntax it can erase. Enums, namespaces that hold values, constructor parameter
properties, decorators, `import x = require(…)`, and `export =` are syntax errors. An `accessor` field becomes an
ordinary field.

### Ahead-of-time compilation (`bloodjs aot`)

`bloodjs aot` compiles JavaScript or TypeScript in two modular stages:

1. **Stage 1 (`aot/blood.blood`, `bloodjs aot blood`):** JS/TS -> pure Blood package (`package.blood` + `<pkg>.blood`), with zero WebAssembly coupling.
2. **Stage 2 (`aot/wasm.blood`, `bloodjs aot wasm`):** Blood package (or JS/TS source) -> WebAssembly (`wasm32-unknown-unknown --emit cdylib`), adding reactor ABI packaging (`reactor.c`) when needed and invoking `blood build`.

```sh
# Stage 1 only: emit a standalone Blood package (for native builds or inspection)
bloodjs aot blood program.ts -o out_pkg --package my_prog
cd out_pkg && blood build --release -o my_prog

# Stage 2 only: compile an existing Blood package to WebAssembly
bloodjs aot wasm out_pkg -o my_mod.wasm --opt s --lto thin

# Composed Stage 1 -> Stage 2: compile JS/TS directly to WebAssembly
bloodjs aot wasm module.ts -o my_mod.wasm --package my_mod \
  --import-module host --export-prefix app_ --keep-blood out_wasm

# Backwards-compatible legacy form: emit a Wasm-ready Blood package directory
bloodjs aot module.ts -o out_wasm --package my_mod --wasm-cdylib \
  --import-module host --export-prefix app_
blood build my_mod --target wasm32-unknown-unknown --emit cdylib --release --lto=full -o my_mod.wasm
```

From Blood code, call `js.compile_to_blood_package` / `js.emit_blood_package` for Stage 1 and
`js.compile_to_wasm_package` / `js.emit_wasm_package` / `js.wasm_build_args` for Stage 2.

BloodJS chooses between two code generation modes automatically:

- **Typed mode.** When every type is known (from TypeScript annotations or local inference), `bloodjs
  aot` emits plain Blood structs, unboxed numbers, and loops with no VM dependency. On `aot/sim_bench.ts`
  (60,000 ticks), the resulting `wasm32-unknown-unknown` module is under 50 KB raw WASM.
- **Hybrid mode.** When a program uses dynamic JavaScript features or declares a binary reactor ABI,
  `bloodjs aot` precompiles the module to BloodJS bytecode ahead of time and links `js.AotRuntime`
  with zero runtime parsing. Numeric scalar, zero-copy `Uint8Array`, and typed all-`number`
  value-struct functions are additionally lowered to native Blood helpers dispatched directly from
  the VM.

Useful flags:

- `--bundle` resolves relative `./` and `../` TypeScript/JavaScript imports in topological order
  while preserving TypeScript interfaces and type annotations for typed AOT lowering (also enabled
  automatically when the entry file contains relative imports).
- `--no-intl` omits `Intl` installation and CLDR 48 / IANA time zone tables so LLVM LTO strips them
  from WebAssembly and native builds that do not use `Intl`.

For WebAssembly reactors (`--wasm-cdylib`):

- `declare function foo(data: Uint8Array): number` and `declare function bar(data: Uint8Array): void`
  become direct zero-copy WASM imports from `--import-module` (default `env`) routed through
  `js.Host.call_bytes`.
- `export function handle(size: number): Uint8Array` becomes a WASM `@export` prefixed by
  `--export-prefix` returning `(ptr << 32) | len` in linear memory, paired with `_initialize` and
  `memory`.

Run `aot/check.sh` to verify the interpreter-vs-AOT differential checksum and the WASM size and speed
ratchets.

### Snapshots

```blood
let bytes = s.save()
let again = js.Session.restore(bytes)?
```

A snapshot holds the session's variables, functions, heap, loaded modules, and any generator or async
function that is waiting, even one waiting for your host. In that case `pending()` on the restored
session lists the ids to answer. A snapshot does not hold your layer: a restored session calls whichever
`js.Host` it runs under, and its host functions need no second `define`.

`restore` fails with `NotSnapshot`, `OtherBuild` or `Damaged`. Snapshots do not carry over to an engine
with different built-ins or bytecode. **Restore only snapshots your own program saved and kept safe.** The
checksum finds damage, not tampering.

## Limits

Configure `js.Limits` for each run, `Session.eval`, or `Session.resume`:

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
garbage collector, standard library, persistent sessions, sync and async host functions,
host-supplied ES modules, TypeScript syntax, timer and `fetch` hooks, isolate snapshots, and
`bloodjs` CLI work today. Planned work includes `Intl` ranges and durations.

## Architecture

The engine is a single Blood package at the repository root, organized by directory:

| Path | Contents |
| --- | --- |
| `engine.blood` | `js.run_source` and `js.Ending` |
| `session.blood` | `js.Session`: `eval`, `resume`, `close`, and the `define` family |
| `snapshot.blood` | `Session.save` and `Session.restore` |
| `syntax/` | lexer, parser, AST, text, and numbers |
| `compile/` | scope resolution and bytecode generation |
| `aot/` | typed IR, Blood/WASM emitter, `AotRuntime`, bytecode packing, and CI ratchets |
| `vm/` | interpreter, `js.Limits`, calls, properties, coroutines, and jobs |
| `heap/` | values, object shapes, and the garbage collector |
| `builtins/` | standard library |
| `regexp/` | pattern compiler and matcher |
| `unicode/` | character sets, case, normalization, and collation |
| `web/` | URL parsing and host names |
| `cmd/bloodjs/` | command-line runner package |
| `examples/` | embedding examples, and `check.sh`, which runs them |
| `conformance/` | runner for IsoJS's recorded conformance cases |
| `tools/` | generators for the Unicode, locale, and time zone tables |

See [ARCHITECTURE.md](ARCHITECTURE.md) for design details and known gaps.

## Performance

On IsoJS's 15 benchmark programs, a `--lto=full` build of BloodJS finishes a whole program 1.08 times
as fast as IsoJS on the geometric mean, because it starts sooner. Once warm, it reaches 0.77 of
IsoJS's throughput. Both engines ran on the same busy machine.
[ARCHITECTURE.md](ARCHITECTURE.md#speed) lists every program and how we measured it.

## Security model

- **No ambient I/O.** Scripts have no `fs` or `process`, and no `fetch` or timers unless you define
  them. Only the `js.Host` layer communicates outside the VM.
- **No dynamic code.** The engine disables `eval` and `with`, refuses to compile strings passed to
  `Function`, and runs every script in strict mode.
- **Separate isolates.** Scripts can modify built-in prototypes, unlike in IsoJS. Each `run_source`
  call and each `Session` owns its own VM, so mutations stay inside that isolate. Scripts within one
  session share state, so give each untrusted party its own session.
- **Named host functions only.** A script can call only the host functions you define, and your
  `js.Host` layer decides what each one does. Treat arguments, module specifiers, and `fetch` requests as
  untrusted input.
- **Bounded execution.** The VM checks resource limits as it runs, and built-ins charge their work
  against the same limits.
- **Copied boundary.** Results, host-function arguments, and host replies cross as JSON text or copied
  bytes, never as live heap objects.

BloodJS runs inside your process. Add an operating system sandbox if you need a second isolation
boundary.

## Language scope

BloodJS targets modern strict-mode JavaScript, including `let` and `const`, destructuring, spread,
arrow, async, and generator functions, classes, `using`, and top-level `await` and `return`.
Built-ins include:

- **ECMAScript.** `Object`, `Array`, `String`, `Number`, `BigInt`, `Symbol`, `Math`, `JSON`, `Date`,
  `RegExp`, `Promise`, `Proxy`, `Reflect`, `Atomics`, `Iterator` helpers, typed arrays, resizable
  `ArrayBuffer`, `DisposableStack`, and strong and weak collections.
- **Internationalization.** `Intl.NumberFormat`, `Intl.DateTimeFormat`, `Intl.RelativeTimeFormat`,
  `Intl.Collator`, `Intl.PluralRules`, `Intl.ListFormat`, `Intl.Locale`, `Intl.DisplayNames`,
  `Intl.Segmenter`, `Intl.getCanonicalLocales`, and `Intl.supportedValuesOf`. The engine embeds CLDR
  48 text for 45 languages and the rules of every IANA time zone, so results never depend on the
  host.
- **Web and Node.** `URL`, `URLSearchParams`, `URLPattern`, `Headers`, `Request`, `Response`,
  `Blob`, `File`, `FormData`, `EventTarget`, `AbortController`, `performance`, `crypto`,
  `TextEncoder`, `TextDecoder`, `ReadableStream`, `WritableStream`, `TransformStream`,
  `BroadcastChannel`, `MessageChannel`, `structuredClone`, `console`, and `Buffer`.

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
