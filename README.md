# BloodJS

A confined JavaScript engine in Blood, rewritten from IsoJS. A program can reach nothing but the
console, clock and random numbers its embedder hands it, and a run stops at limits on steps, memory,
stack and time.

    blood build bloodjs.main --release --lto=full -o bloodjs
    ./bloodjs program.js

From Blood:

    match js.run_source("return [1, 2].map(x => x * 2)", js.Limits {}) {
        .Returned(json) => …            // [2,4]
        .Threw { name, text } => …
        .Rejected { line, column, message } => …
        .Halted(limit) => …
    }

Test it with `blood test js`. To compare it with IsoJS, run its recorded cases:

    conformance/run.sh ./bloodjs path/to/isojs/conformance/cases

[ARCHITECTURE.md](ARCHITECTURE.md) explains the design, what differs from IsoJS and what is missing.
