// An Effect program that BloodJS runs inside a confined isolate. A load fails
// twice with a typed error, and a retry in a forked fiber decodes the third.
// `bun run build` bundles it to app.js, and `bloodjs app.js` runs it.
import { Console, Effect, Fiber, Ref, Schedule, Schema } from "effect"

const User = Schema.Struct({ name: Schema.String, calls: Schema.Number })
const decodeUser = Schema.decodeUnknownSync(User)
const calls = Ref.makeUnsafe(0)

// card:start
class Offline extends Schema.TaggedError<Offline>()(
  "Offline", { host: Schema.String }) {}

// Fails with a typed Offline twice, then decodes a User.
const load = Effect.gen(function* () {
  const n = yield* Ref.updateAndGet(calls, (c) => c + 1)
  if (n < 3) return yield* new Offline({ host: `db-${n}` })
  return decodeUser({ name: "Ada", calls: n })
})

Effect.runPromise(Effect.gen(function* () {
  const retried = Effect.retry(load, Schedule.recurs(5))
  const fiber = yield* Effect.forkChild(retried)
  const user = yield* Fiber.join(fiber)
  yield* Console.log(`${user.name} loaded after ${user.calls} calls`)
}))
// card:end
