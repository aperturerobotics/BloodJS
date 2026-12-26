# BloodJS architecture

BloodJS runs untrusted JavaScript in a process that gives the program nothing. It is a rewrite of
IsoJS (Go, revision `29a4af59`) in Blood. This file says how the engine works, where each IsoJS
package went, what differs on purpose and what comes next.

## From source to result

    source ─ lexer, parser ─▶ Ast ─ resolve ─▶ Resolution ─ codegen ─▶ Module ─ link ─▶ Code
                                                                                          │
    Ending ◀─ crossing to JSON ◀───────────── Vm: stack, frames, heap, job queue ◀────────┘

A program is the body of an async function. It may `await` and `return` at its top level, and a
program that ends in an expression statement returns that value. `js.run_source(source, limits)` is
the whole API. It answers with an `Ending`: returned JSON, a thrown value, a rejected source with its
line and column, or the limit that stopped the run.

## Decisions

**The package has no capabilities.** `js/package.blood` declares `caps: []`, so the Blood compiler
refuses any file, socket, clock or random source in the engine. A program sees the outside only
through the `js.Host` service: `log`, `now_ms`, `random` and `random_bytes`. The embedder provides a layer for it, and
functions that can reach the host say so with `needs { Host }`.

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
keys instead, and built-ins pass over its gaps. `js/vm/sparse.blood` moves elements between the two.

**One stack, no native recursion for program calls.** A call lays the callee's frame over its
arguments. Program functions calling program functions stay inside one `exec` loop. Only a built-in
that calls back into the program nests another. `Limits.stack` gives the native stack a run may use.
The parser, the resolver and built-ins count their depth against it and fail with an error, so deep
input cannot crash the process.

**Instructions take their operands with them.** Most operands are locals and small numbers, so `fuse` in
`js/compile/codegen.blood` folds the instruction that would push one into the operator, comparison, jump or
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

## Modules

| BloodJS | What it does | IsoJS packages |
| --- | --- | --- |
| `js/syntax` | text, numbers, lexer, parser, AST | `syntax`, `strings`, parts of `compiler` |
| `js/compile` | scopes and captures, bytecode | `compiler`, `bytecode` |
| `js/regexp` | pattern compiler, backtracking matcher | `regex` |
| `js/unicode` | character sets, case, normalization, the order of text, and the tables behind them | `strings`, `regex` |
| `js/heap` | arenas, values, shapes, tables, buffers, collector | `value`, `collector`, `internal/table` |
| `js/vm` | interpreter, calls, properties, conversion, iteration, coroutines, jobs | `vm`, `exec`, `runtime` |
| `js/web` | the URL parser, host names, form encoding | `builtins/web` |
| `js/builtins` | the standard library | `builtins/*` |
| `js/engine.blood` | public API, results as JSON | `core`, `engine`, `isojs.go` |
| `cmd/bloodjs` | the command | `cmd/isojs` |
| `conformance` | IsoJS's recorded cases, as a ratchet | `conformance` |

IsoJS's `sessions`, `snapshot`, `hostfunc`, `foundation` and `std` have no counterpart yet. Its `gpu`,
`mobile`, `mobilegpu` and `live` packages are outside this rewrite.

`perl tools/unicode.pl > js/unicode/tables.blood` writes the Unicode tables from the data that comes with
Perl. They are at Unicode 17.0.0.

## Tests

`blood test js` runs the unit tests and the engine tests, which are JavaScript programs with their
expected results.

`conformance/run.sh BLOODJS CASES_DIR` runs IsoJS's own recorded cases. `conformance/passing.txt` lists
the cases that agree, and the default mode fails if one stops agreeing. Each case lands in one group:

- **pass**: the output is the recording, byte for byte.
- **place**: both engines reject the source at the same line and column. The wording differs.
- **reject**: both reject the source at different places. A source can also land here because it uses
  syntax BloodJS does not have.
- **skip**: the case needs TypeScript, IsoJS's host fixture, a fixed clock or added globals.
- **fail**: everything else.

## Differences from IsoJS on purpose

IsoJS follows a dialect in several places. BloodJS follows ECMAScript there:

- `sort()` with no comparator compares text. IsoJS sorts numbers by value.
- `Reflect`, `Proxy`, `Symbol()` and `Symbol.for` exist, and classes can extend built-ins.
- `new String`, `new Number` and `new Boolean` make wrapper objects.
- Typed arrays inherit their methods from `%TypedArray%`, and `Uint8Array` converts arguments as the others do.
- `super.x` works in every method, arrow and destructuring target.
- Every program is strict code, so octal literals, `with` and names such as `yield` are refused.
- `await x` always waits at the top level, but a declaration may take the name, as in IsoJS. Reading it back
  there takes `\u0061wait`. IsoJS refuses some programs that do so, by rules of its own.
- An `import` inside a block or function is refused when the program is parsed. IsoJS throws when it runs.
- What an `import` binds cannot be assigned.
- `using` disposes of what it declares when its block ends. IsoJS reads the declaration and never disposes.
- `/\w/i` does not match `ſ`. Only a pattern with `u` or `v` folds it to `s`.
- `Math.sumPrecise` rounds negative sums correctly. IsoJS copies its reference host's error of one last place.
- Functions convert to text in arithmetic. IsoJS throws.
- `Array.fromAsync` is an ordinary function to `Object.prototype.toString`.
- URLs follow WHATWG where the `url` crate differs: a drive letter written `C|` becomes `C:`. `Headers` gives
  `set-cookie` in its place among the names, and arguments convert with the program's `toString`.

BloodJS also counts steps and live bytes its own way. A limit stops the same runaway programs, but
not at the same instruction, so IsoJS's exact step cases do not apply.

## Known gaps

- No `export`, private members, static blocks or TypeScript. An `import` finds only what the host already
  provides: a global by its module name, or `url`, `util` and `buffer`.
- No `DisposableStack` or `AsyncDisposableStack`.
- An `ArrayBuffer` cannot be resized or transferred.
- `\p{…}` in a pattern does not know the emoji sequence properties such as `RGI_Emoji`.
- Weak collections hold their keys strongly.
- `shift`, `splice`, `sort` and the other methods that move elements in place refuse an array longer than
  `Limits.array`, or one with an element that is an accessor or has attributes of its own.
- Local time is UTC. A `timeZone` option takes UTC, GMT and fixed offsets, and refuses any other zone.
- `toLocaleString` knows the number marks and digits of every CLDR locale. Percentages and currencies are
  written for English only and refused elsewhere, and units and compact notation are always refused.
- Dates have American and British forms. Every other locale and calendar gets the American, Gregorian one.
- `localeCompare` knows the root order of Latin letters and punctuation and what some 30 languages change in it.
  Chinese and Japanese characters compare by code point, and Canadian French compares accents from the front.
- There is no `Intl` object.
- A host name that has other than ASCII characters or an `xn--` label is refused beyond 1,024 bytes.

## Milestones

1. **Core** (done): syntax, bytecode, machine, collector, objects, built-ins, promises, the ratchet.
2. **ECMAScript parity**: private members and static blocks. IsoJS refuses both, and 128 of its cases record
   that, so adding them lowers the count of cases that agree.
3. **Embedding**: host functions, sessions that keep bindings, modules a host supplies.
4. **Resumption**: snapshots. Ids, dense arenas and heap frames already make machine state plain
   data, so a snapshot is a write of the arenas and not a graph walk.
5. **Web and Node library**: `Intl`, and names of months and zones beyond English.
6. **Speed**: measured against IsoJS's `conformance/bench` programs. A release build with `--lto=full` spends
   9 to 24% fewer cycles on them than one without.
