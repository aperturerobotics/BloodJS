// A typed Effect program that BloodJS runs inside a confined isolate.
// Bundle it with `bun build app.ts --outfile=app.js`, then run `bloodjs app.js`.
import { Console, Effect, Fiber, Ref, Schedule, Schema } from "effect"

class Offline extends Schema.TaggedError<Offline>()("Offline", {
  host: Schema.String,
}) {}

const User = Schema.Struct({ name: Schema.String, age: Schema.Number })

// card:start
const load = (calls: Ref.Ref<number>) =>
  Effect.gen(function* () {
    const n = yield* Ref.updateAndGet(calls, (c) => c + 1)
    if (n < 3) return yield* new Offline({ host: `replica-${n}` })
    return Schema.decodeUnknownSync(User)({ name: "Ada", age: 36 })
  })

const main = Effect.gen(function* () {
  const calls = yield* Ref.make(0)
  const retried = load(calls).pipe(Effect.retry(Schedule.recurs(5)))
  const user = yield* Fiber.join(yield* Effect.forkChild(retried))
  yield* Console.log(`${user.name}, ${user.age}, after ${yield* Ref.get(calls)} calls`)
  yield* new Offline({ host: "eu-1" }).pipe(
    Effect.catchTag("Offline", (e) => Console.log(`typed error: ${e.host} offline`)),
  )
})

Effect.runPromise(main)
// card:end
