# BloodJS architecture

BloodJS runs untrusted JavaScript in a process that gives the program nothing. It is a rewrite of
IsoJS (Go, revision `29a4af59`) in Blood. This file says how the engine works, where each IsoJS
package went, what differs on purpose and what comes next.

## From source to result

    source ─ lexer, parser ─▶ Ast ─ resolve ─▶ Resolution ─ codegen ─▶ Module ─ link ─▶ Code
                                                                                          │
    Ending ◀─ crossing to JSON ◀───────────── Vm: stack, frames, heap, job queue ◀────────┘

A program is the body of an async function. It may `await` and `return` at its top level, and a
program that ends in an expression statement returns that value. `js.run_source(source, limits)` runs one
program in a machine of its own. `js.Session` keeps a machine and runs source after source in it. Both
answer with an `Ending`: returned JSON, a thrown value, a rejected source with its line and column, or the
limit that stopped the run. A session also answers `Waiting` when it needs a reply from the host to go on.

## Decisions

**The package has no capabilities.** `package.blood` declares `caps: []`, so the Blood compiler
refuses any file, socket, clock or random source in the engine. A program sees the outside only
through the `js.Host` service: `log`, `now_ms`, `random`, `random_bytes` and `call`, and operations for
async calls, requests, timers and modules that refuse unless the layer has its own. The embedder provides a
layer for it, and functions that can reach the host say so with `needs { Host }`.

**Heap values are ids, not references.** An `ObjId` or `StrId` is a slot and a generation. Blood frees
memory by ownership, and a JavaScript heap has cycles, so an arena owns every object and the
interpreter copies ids freely while it changes the heap. When the collector frees a slot it moves the
slot's generation on. A value the machine forgot to hold then traps at its next use instead of
quietly naming another object.

**A value is 16 bytes and `Copy`.** `Value` is an enum, so a `match` that forgets a kind does not compile.
A property key is one word: an interned string, a symbol or an array index. The first string used as a key becomes
the interned one for its text, so most keys are never copied.

**Objects share shapes.** A shape maps keys to slots and names the prototype. Adding a property
follows a transition, so objects built the same way share a shape and an inline cache can check one
number. An object with more than 64 keys, or one that loses or redefines a key, gets a shape of its own.
A key deleted from such a shape leaves a gap, and the shape closes its gaps once they are many, so
deleting every key takes linear time.
Arrays, typed arrays and functions find some names outside their slots, so each of these starts from an
empty shape of its own even when a program gives them all one prototype. Array elements live in a dense vector beside the slots.
An array whose elements lie far apart, or have attributes of their own, keeps them in slots under index
keys instead, and built-ins pass over its gaps. `vm/sparse.blood` moves elements between the two.
`shift`, `splice`, `sort` and the other methods that change an array in place move plain elements in bulk.
When an element has an accessor or attributes, a prototype has elements, or the array is closed or far longer
than what it holds, they follow the standard's steps instead, one present element at a time.

**A character class can hold strings.** `\q{…}` and the emoji sequence properties put strings of several
characters beside a class's ranges. The compiler merges the strings into the smallest set of branches that
share beginnings and ends, and the matcher tries longer strings first. Compiling them costs steps, and a
pattern that names too many is refused.

**A private name is a binding, and a private member is a property.** Evaluating a class makes a new name for
each `#x` it declares and binds it in the class's scope, where methods capture it like a `const`. So nested
classes, shadowing and classes made in a loop need no rules of their own. `o.#x` searches the shape of `o`
alone, under a key of a kind that nothing else looks for: listing, copying and JSON pass over it, freezing
leaves it writable, and a proxy's handler never hears of it. Each instance has a slot for every private method as
well as every field, and all of them count toward the 64 keys of a shared shape. `vm/private.blood` has the rest.

**TypeScript is JavaScript with its types skipped.** With `Limits.typescript` the parser reads past annotations,
type declarations, overloads, modifiers, type arguments and assertions, as esbuild's parser does. It builds no
tree for them and checks none of them. The nodes that remain keep their places in the source, so line numbers need no
map, and nothing after the parser knows that there were types. `syntax/types.blood` skips the types, and
`syntax/parser.blood` calls it where one may stand, only in this mode.

One token of lookahead tells most types apart. Two forms need more, so the parser tries them and goes back when
they do not fit. Type arguments in an expression, as in `f<T>(x)`, are tokens without a tree, and TypeScript's own rule about
the next token decides. An arrow with a return type between `?` and `:` is read whole, because its first colon
may be the conditional's. The parser remembers by position how each attempt ended, and stops a source
that makes it read much more than its own length again. This keeps hostile nesting from taking exponential time.

What needs code of its own is a `SyntaxError`: enums, namespaces that hold values, constructor parameter
properties, decorators, `import x = …` and `export = …`. Node's type stripping draws the same line, except that
BloodJS also reads `<T>x`. `accessor` is read as a modifier and dropped, which leaves an ordinary field. An `import` goes only if
it says `type`, or if each of its names does, because the parser cannot know whether another module's export is a type.

**One stack, no native recursion for program calls.** A call lays the callee's frame over its
arguments. Program functions calling program functions stay inside one `exec` loop. Only a built-in
that calls back into the program nests another. `Limits.stack` gives the native stack a run may use.
The parser, the resolver and built-ins count their depth against it and fail with an error, so deep
input cannot crash the process.

**Instructions take their operands with them.** Most operands are locals and small numbers, so `fuse` in
`compile/codegen.blood` folds the instruction that would push one into the operator, comparison, jump or
property read that pops it. Every jump target goes through `here`, which sets a fence that nothing is
folded across.

**Functions that wait keep their frame on the heap.** Generators, async functions and async
generators are one mechanism, the `Coroutine`: its frame, operands and handlers move off the stack at a
`yield` or `await` and back on resumption. A `for`-`of` over a generator enters its frame like that of a call, in
the same `exec` loop.

**The collector is mark and sweep, at known points.** It runs only when the machine spends fuel, at a
call or a backward jump, or before it makes an `ArrayBuffer`. At those points every live value is on
the stack, in a root list or in a global. A built-in or instruction that keeps a value across one
calls `hold`, or `hold_key` for a key. What a built-in held goes when it returns, what an instruction
held when the loop next enters a frame or jumps back, and what a proxy operation held when it ends. A
built-in that catches a throw goes back to the `Savepoint` it took first, because what failed did not
clean up. With `Limits.stress` the collector runs at each point, and the engine tests run their
programs that way too.

**Failures are typed.** `fails { Fault }` marks what can throw. A `Fault` is a `Throw` the program can catch
or a `Halt` it cannot. Limits cover steps, live bytes, objects, strings, array length, wall time and
native stack. The machine checks them when it spends its fuel. A built-in calls `tick` for each element
it goes through, because a program can claim any length, and grows an array only with `append_item`,
which also checks the array limit. It makes a string of the program's with `made_text` and a bigint with
`big_value`, which refuse what is too large, and calls `spend` for slow work that allocates little.

**Live bytes are measured, and measured in time.** At each collection `heap_bytes` and `vm_bytes` add
up estimates of what every live thing holds, and a program over `Limits.memory` halts. Between
collections `charge` and `grow` count what is allocated. `pace` lets a program allocate up to what the
limit leaves, but never less than `MEMORY_SLACK`, 4 MiB, or half a smaller limit, so it can pass its
limit by about that much before the collector looks. `final_check` looks once more when the program ends. Whatever can grow with use belongs in both the measure and the count.
An array that takes many elements at once asks `has_room` or `take_room` first, before it allocates them, and
a write far past the end of an array that would not fit makes the array sparse.

**A session links each turn into one `Code`.** A turn is compiled against the lengths of the session's
tables, so its instructions name entries by their final numbers and nothing is patched afterwards. A
top-level `var` or function is a property of the global object. A `let`, `const`, class or import lives in a
cell that `Publish` offers, and `vm/scope.blood` puts it in the session's scope only if the turn ends well.
Later turns find names when they run, the scope before the global object. Publishing clears the inline
caches, because a binding may now hide a global that a cache answers for. Once code has doubled since the
last search, `drop_dead_units` frees the turns that left no function behind. A freed turn that has a live
one after it keeps empty entries, because instructions name entries by number.

**A host function is a name.** `Session.define` makes a built-in, `HostCall`, that holds its name and passes
it to `Host.call` with its arguments as JSON. The heap holds no pointer to the host, so the engine still
has no capabilities, and a restored session needs nothing bound again. The machine checks the clock when
the call returns.

**The engine never waits for the outside.** A call the host answers later is an entry in `vm.pending`: an id,
and the promise or timer callback the answer goes to. When no job is left and the turn's promise is still
pending, `wait_for` throws a hole, a value no program can throw, and `drive` ends the call to `eval` with
`Waiting`. Every suspended function already has its frame on the heap, so nothing else needs saving.
`Session.resume` delivers the answers and calls `advance_turn`, which goes on from `vm.turn`. A promise inside a
result can wait as well. Its JSON is then written again from the start, so a `toJSON` or getter may run twice.
Timers and `fetch` use the same table, so the embedder's event loop owns all scheduling.

**A module's exports are cells.** Linking makes a cell for each exported binding, and an importer's slot holds the
exporter's cell, so a binding is live without a lookup. `load_from` follows links depth first and compiles what
is new, and `check_links` makes sure that each finds what it names in the others, all before anything runs. If
one fails, all that came with it go and none has run. When a limit stops a turn, the modules not yet over are
forgotten and their bodies ended, so importing one again starts it anew. Each body first makes its
functions, then waits for one job at least and for the promises of the bodies before it, so modules in a
cycle find each other's functions. Bodies loaded together run one after another, where ECMAScript lets independent ones that `await` overlap. A
namespace is an object whose accessors read the cells. Compiling adds to `Code`, which running code borrows, so
`import()` only notes its request in `vm.imports`, and `advance_turn` serves it when no code runs.

**A snapshot is a write of the arenas.** Between calls nothing runs, even when a turn waits, ids are
numbers and waiting functions keep their frames on the heap, so `snapshot.blood` packs each table as it is and follows no reference. A
built-in is written as its number, so the bytes mean something only to the build that wrote them. The
header holds a digest of a new machine's heap, which changes with the built-ins, and of
`SNAPSHOT_FORMAT`. **Raise `SNAPSHOT_FORMAT` when an instruction changes its place or meaning, or when the
packed fields change**, because the digest does not see that. Maps are written by key, so equal sessions
give equal bytes however they grew. A second digest finds damage. Neither finds
tampering, so an embedder must restore only bytes it kept safe. In a release build on one busy server, a
new session took 90 KB, 2.4 ms to save and 1.6 ms to restore. One holding 200,000 small objects took
8.3 MB, 69 ms and 56 ms.

**A formatter is a row in a pool.** Each `Intl` formatter reads its options once and keeps them, with the patterns
they lead to, as a `Format` in `heap.formats`. The object holds only the row's number, so the collector frees both
together, and a snapshot packs them like any other table. `toLocaleString` and `localeCompare` run the same code
without keeping a row. Making a `DateTimeFormat` compares the fields it is asked for with every pattern of its
locale, as CLDR prescribes, so it costs about ten times as much as writing a date with it.

**Locales and time zones are tables in the engine.** The engine has no capability to read the host's.
`builtins/locale_data.blood` holds CLDR's patterns and names as text, and a locale keeps only what its parent has
otherwise. `builtins/zone_data.blood` holds each zone as its past changes and the rule that goes on after them, so a
date in any year finds its offset. They add 0.9 MB of source, and new rules for a zone need a new build.

## Modules

| BloodJS | What it does | IsoJS packages |
| --- | --- | --- |
| `syntax` | text, numbers, lexer, parser, AST | `syntax`, `strings`, parts of `compiler` |
| `compile` | scopes and captures, bytecode | `compiler`, `bytecode` |
| `regexp` | pattern compiler, backtracking matcher | `regex` |
| `unicode` | character sets, case, normalization, the order of text, and the tables behind them | `strings`, `regex` |
| `heap` | arenas, values, shapes, tables, buffers, collector | `value`, `collector`, `internal/table` |
| `vm` | interpreter, calls, properties, conversion, iteration, coroutines, jobs | `vm`, `exec`, `runtime` |
| `web` | the URL parser, host names, form encoding | `builtins/web` |
| `builtins` | the standard library | `builtins/*` |
| `engine.blood` | `run_source`, results as JSON | `core`, `engine`, `isojs.go` |
| `session.blood`, `vm/scope.blood` | turns and the names they share | `sessions` |
| `snapshot.blood` | a session as bytes | `snapshot` |
| `vm/modules.blood` | built-in modules, and loading and linking the host's | `compiler`, `vm` |
| `builtins/host.blood` | calls of the embedder's functions, timers, `fetch` | `hostfunc`, parts of `std` |
| `cmd/bloodjs` | the command | `cmd/isojs` |
| `examples` | embedders: one script, a session with snapshots, a confined folder, `fetch` over sockets | |
| `conformance` | IsoJS's recorded cases, as a ratchet | `conformance` |

IsoJS's `foundation` and `std` have no counterpart yet. Its `gpu`,
`mobile`, `mobilegpu` and `live` packages are outside this rewrite.

`perl tools/unicode.pl > unicode/tables.blood` writes the Unicode tables from the data that comes with Perl.
`tools/emoji.pl` writes `unicode/emoji.blood` from the two emoji sequence files that Unicode publishes. Both are at
Unicode 17.0.0. `perl tools/locales.pl FOLDER > builtins/locale_data.blood` writes the locale tables from the JSON
packages of CLDR 48, and `perl tools/zones.pl /usr/share/zoneinfo FOLDER > builtins/zone_data.blood` the time zones
from compiled tzdata, at 2026f.

## Tests

`blood test` runs the unit tests and the engine tests, which are JavaScript programs with their
expected results. `examples/check.sh` runs each example and compares its output with the `output.txt` beside it.
CI runs both, with `blood check` and `blood lint`.

`conformance/run.sh BLOODJS CASES_DIR` runs IsoJS's own recorded cases. `conformance/passing.txt` lists
the cases that agree, and the default mode fails if one stops agreeing. Each case lands in one group:

- **pass**: the output is the recording, byte for byte.
- **place**: both engines reject the source at the same line and column. The wording differs.
- **reject**: both reject the source at different places. A source can also land here because it uses
  syntax BloodJS does not have.
- **skip**: the case needs IsoJS's host fixture, a fixed clock or added globals.
- **fail**: everything else.

## Differences from IsoJS on purpose

IsoJS follows a dialect in several places. BloodJS follows ECMAScript there:

- `sort()` with no comparator compares text. IsoJS sorts numbers by value.
- `Reflect`, `Proxy`, `Symbol()` and `Symbol.for` exist, and classes can extend built-ins.
- `new String`, `new Number` and `new Boolean` make wrapper objects.
- Typed arrays inherit their methods from `%TypedArray%`, and `Uint8Array` converts arguments as the others do.
- `super.x` works in every method, arrow and destructuring target.
- Classes can have private members and static blocks. IsoJS refuses both, and some of its cases record that.
- Every program is strict code, so octal literals, `with` and names such as `yield` are refused.
- `await x` always waits at the top level, but a declaration may take the name, as in IsoJS. Reading it back
  there takes `\u0061wait`. IsoJS refuses some programs that do so, by rules of its own.
- An `import` inside a block or function is refused when the program is parsed. IsoJS throws when it runs.
- What an `import` binds cannot be assigned.
- `using` disposes of what it declares when its block ends. IsoJS reads the declaration and never disposes.
- Sorting a sealed or otherwise closed array that has holes throws a `TypeError`. IsoJS fills the holes.
- `/\w/i` does not match `ſ`. Only a pattern with `u` or `v` folds it to `s`.
- `Math.sumPrecise` rounds negative sums correctly. IsoJS copies its reference host's error of one last place.
- Functions convert to text in arithmetic. IsoJS throws.
- `Array.fromAsync` is an ordinary function to `Object.prototype.toString`.
- URLs follow WHATWG where the `url` crate differs: a drive letter written `C|` becomes `C:`. `Headers` gives
  `set-cookie` in its place among the names, and arguments convert with the program's `toString`.
- `Intl` exists. In IsoJS `typeof Intl` is `"undefined"`.
- `Promise.resolve` and `Promise.try` throw a `TypeError` when `this` is not a constructor. IsoJS ignores
  `this`.
- `copyWithin` throws when it has to fill a hole of an array that cannot grow. IsoJS fills it.
- TypeScript is stripped, not checked. IsoJS also refuses some of what a type checker would, such as an overload
  without an implementation or a second declaration of a `declare`d name, and BloodJS runs those programs. It also
  reads `<T>x`, which IsoJS refuses.

BloodJS also counts steps and live bytes its own way. A limit stops the same runaway programs, but
not at the same instruction, so IsoJS's exact step cases do not apply.

## Known gaps

- A typed array in a host function's arguments crosses as an object of its elements. Replies can hold bytes.
- A host function cannot stream a body or belong to a lazy namespace, as IsoJS's can.
- `fetch` ignores `signal`, and reads and writes whole bodies.
- There is no `setInterval`.
- `Object.getOwnPropertyDescriptor` shows a host module's exports as accessors. A module that declares
  `using` at its top cannot export its own bindings.
- A snapshot is taken between turns or while one waits for the host, never while code runs.
- Without a module from the host, an `import` finds a global by its module name, or `url`,
  `util` and `buffer`.
- `shift`, `splice`, `sort` and the other methods that change an array in place refuse a receiver that is not
  an array.
- Local time is UTC, also where no `timeZone` is given. That option takes every IANA zone and fixed offsets.
- `Intl` has patterns and names for 45 languages and their regions. Any other locale gets its own number marks and
  digits, and American English for the rest.
- Outside English, 28 groups of time zones have names and any other zone is written as its offset from GMT, and
  25 currencies have names and any other is written as its code.
- Dates are Gregorian, or Buddhist for Thai and Persian for Persian. Any other `calendar` counts as Gregorian.
- `Intl` has no `DurationFormat`, `formatRange` or `formatRangeToParts`, and `DisplayNames` knows English only.
- `localeCompare` knows the root order of Latin letters and punctuation and what some 30 languages change in it.
  Chinese and Japanese characters compare by code point, and Canadian French compares accents from the front.
- A host name that has other than ASCII characters or an `xn--` label is refused beyond 1,024 bytes.

## Where `Intl` differs from Node

Node 22 formats with ICU and the same CLDR 48, and served as the reference. ECMA-402 leaves much of the text to
the implementation, and BloodJS writes these cases otherwise on purpose:

- A `timeZone` stays as given, so `Asia/Kolkata` does not become `Asia/Calcutta`.
- A plain space stands before AM and PM in `formatToParts` too, where Node has U+202F.
- A currency's own number of decimals applies only in standard notation, as ECMA-402 says.
- English in countries such as Germany writes currencies with that country's marks, as CLDR says.
- `pluralCategories` come in the order zero, one, two, few, many, other.
- A fraction of a second always shows when asked for. Node drops it beside some other fields.

## Speed

IsoJS's `conformance/bench` programs compare the two engines. A `--lto=full` release build of BloodJS and a plain
`go build` of IsoJS ran in turn on the same machine, a Ryzen 9 5950X that had other work, with a load near 30 on its
32 threads. The times are the medians of 21 runs of the whole process. The rates are the medians of 7 processes that
each repeat the program for one second. IsoJS keeps dead objects unless it runs with `-collect`, so its rate is the
better one of the two modes.

| Program | BloodJS ms | IsoJS ms | BloodJS runs/s | IsoJS runs/s | Throughput ratio |
| --- | ---: | ---: | ---: | ---: | ---: |
| `array_push_map_filter` | 22.9 | 34.1 | 61.0 | 61.3 | 1.00 |
| `array_sort_numbers` | 20.3 | 10.8 | 65.3 | 227.5 | 0.29 |
| `async_await_loop` | 9.8 | 8.8 | 283.7 | 438.0 | 0.65 |
| `class_methods` | 22.2 | 24.5 | 55.7 | 57.3 | 0.97 |
| `closure_calls` | 20.7 | 21.4 | 61.7 | 73.8 | 0.84 |
| `fib_recursive` | 9.7 | 11.4 | 159.0 | 178.6 | 0.89 |
| `generator_loop` | 24.3 | 24.4 | 46.2 | 57.9 | 0.80 |
| `iterator_helpers` | 26.6 | 47.9 | 42.0 | 29.7 | 1.41 |
| `json_roundtrip` | 15.5 | 20.3 | 106.7 | 131.0 | 0.81 |
| `loop_arith` | 24.0 | 17.1 | 41.8 | 74.3 | 0.56 |
| `map_set_ops` | 35.2 | 30.5 | 46.4 | 67.9 | 0.68 |
| `object_alloc` | 19.0 | 41.7 | 103.2 | 100.7 | 1.02 |
| `record_reads` | 13.8 | 13.8 | 116.9 | 116.0 | 1.01 |
| `regex_scan` | 7.3 | 7.2 | 360.0 | 744.0 | 0.48 |
| `string_build` | 6.2 | 6.7 | 546.9 | 700.0 | 0.78 |
| an empty program | 2.8 | 4.9 | | | |

On the geometric mean BloodJS finishes a whole program 1.08 times as fast as IsoJS, and starts in about half the
time. Without that start it would take 1.16 times as long. Once warm it reaches 0.77 of IsoJS's throughput. It leads
where a program goes through iterators, and trails most in sorting numbers, scanning with a pattern and bare
arithmetic. Other work on the machine moves a single row by a tenth or more, so read small differences as ties.

## Milestones

1. **Core** (done): syntax, bytecode, machine, collector, objects, built-ins, promises, the ratchet.
2. **ECMAScript parity** (done): private members and static blocks.
3. **Embedding** (done): sessions, host functions that answer now or later, timers, `fetch`, and modules a host
   supplies.
4. **Resumption** (done): snapshots of a session between turns, or while one waits.
5. **Web and Node library**: `Intl` for numbers, dates, time zones, relative times, lists, plurals and the order of
   texts (done). Ranges, durations and names in more languages are open.
6. **Speed**: measured against IsoJS's `conformance/bench` programs. A release build with `--lto=full` spends
   9 to 24% fewer cycles on them than one without.
