# HasalaSpec

How Hasala tests behaviour: write down the rules once, and let a checker try the cases.

There are two kinds of check.

## Specs, for anything with steps

A spec is a plain value that does what the feature should do, with nothing of the
app in it: no ledger, no engine, no view model. It lists the actions worth trying
from any state and applies them.

```swift
struct DeckSpec: Spec {
  enum Action: Hashable, CustomStringConvertible { case sort(CategoryID), skip, undo }
  var actions: [Action] { … }            // what to try from here
  mutating func apply(_ a: Action) -> Bool { … }   // false: the spec refuses it
}
```

A `Twin` says how to drive the real thing with the same actions and how to compare
it with the spec. Then:

- `explore(from:_:depth:)` tries **every** sequence of actions up to `depth`. It
  remembers spec states it has seen, so it goes deep cheaply, and on failure it
  reports the shortest sequence that breaks.
- `walk(from:_:walks:steps:)` takes long random walks without remembering states,
  for bugs that hide in state the spec does not model, and shrinks a failure to the
  fewest steps.

Both check after every action that the spec and the real thing took or refused it
alike and that `differences` is empty.

## Properties, for calculations

`forAll(gen) { value in … }` runs a rule over generated values (200 by default) and,
on failure, shrinks the value to the simplest one that still fails. Generators bias
toward edges: 0, ±1, the bounds of a range, empty arrays.

## Budgets

Every check runs at its normal size in `scripts/test.sh`. Set `HASALA_SPEC_DEEP=10`
to multiply walks, values and depth budgets for a long run. Set `HASALA_SPEC_SEED`
to replay a seed a failure printed.

## What this is and is not

Within its bound, `explore` is exhaustive: no sequence is skipped. Past the bound,
and for `walk` and `forAll`, it is a search, not a proof. A spec states the rules; if
the spec and the app share a misunderstanding, both agree and nothing fails. Read a
spec's rules as the product decision they are.
