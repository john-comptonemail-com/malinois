# ADR 0108: A store's test switches are its own, given to it when it is built

- **Status:** accepted (the owner's ruling "1", 2026-11-28; BACKLOG items 254, 264 and 265; the design
  `docs/design/event-store-split.md`)
- **Date:** 2026-11-28

## Context

The event store's test switches (the `…ForTesting` names, in Debug builds only) were statics that every store in the
test process read. The store's queued writes read nine of them on its file queue, while the tests' teardowns reset them
on the main thread. Two raced in ThreadSanitizer runs of release candidates (`checkpointObserverForTesting` in 1.8.2's,
`limitRemovalsKeyForTesting` in 1.10's and 1.14's): a teardown reset one while a write its test had queued still read
it, and a slow write could read the next test's switch. No user meets this: it is the tests' own state. The owner moved
the store's split to 1.16 and kept this one change for 1.15 (ruling "1").

## Decision

1. A store's test switches are one value (`EventStore.SwitchesForTesting`) that a test makes and gives to the store it
   builds; the store keeps it for its life. Every switch is off until the test sets it, no test's switch reaches another
   test's store, and the shared teardown (`TestIsolation`) resets none; a test's own teardown may still turn off the
   switches it set, once its stores are drained (`Item152LockedSaveTests`' turns off five).
2. The value is read and set under a lock, from the main thread and the file queue alike, and a callback is called only
   once the lock is let go. A switch is read when the work that consults it runs, except the checkpoint's observer and
   the write's delay, which are read when a write is queued (item 155's rule).
3. Release builds have neither the value nor the argument that takes it.
4. The tests' folder for the store (`EventStore.rootOverrideForTesting`) stays a static, read and set on the main thread
   only. Work off the main thread that needs the store's folder is handed it: the launch's sweep of waiting clips.
5. A test switch outside the store that the store's file queue reads stays a static, under a lock: the clip thumbnail's
   stall (tests also call the thumbnail's code with no store) and the set-aside log's search count.

## Consequences

- Races of the kind above end for the store's switches. The gate's ThreadSanitizer pass runs the class that holds each
  store to its own switches (`Item265SwitchesTests`).
- A test makes the switches it sets and hands them to each store it builds; a store built without them has every switch
  off.
- ADR 0023's amendment stands (in the store only test seams keep the `nonisolated(unsafe)` marking): the store now keeps
  one, its folder for tests.
- Four statics outside the store that are read off the main thread are not changed (Share's two and the notification
  prompt's two): no user meets them, and they go to 1.16 with the split (item 257's rule 7).
- In 1.16 each part of the split store takes its share of the same value; the tests that make it stay as they are.
- Not taken: the split in 1.15 in any form (the owner's ruling "1": work that 1.16 would redo).
