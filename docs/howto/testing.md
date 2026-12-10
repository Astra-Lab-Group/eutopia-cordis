# Testing

English | [中文](testing.zh.md)

How to test an implementation of this contract: what the invariants assert, and what a
test suite must be able to show.

## Scope

This is a how-to for testing an implementation: the assertions each invariant requires,
the shapes those assertions take, and the failures a suite must reproduce. A test
framework's choice is the implementer's.

## What a suite must prove

Six invariants from [Composition](../reference/composition.md), each with an assertion:

| Invariant | Assertion |
|:--|:--|
| No effect lacks an inverse | `an effect's revert withdraws the binding it provided` |
| Inverses compose in reverse | `two registered inverses run in reverse registration order` |
| Each instance has its own accumulator | `unloading one instance leaves its sibling loaded` |
| Unload stops provision first | `a provider's own binding is unreadable from its first inverse` |
| Classification is complete | `every declarer of a changed key is notified` |
| Writes commute | `two writes to distinct keys read back the same in either order` |

Four more clauses the suite carries, because the contract states them and an assertion is
the only way to hold an implementation to them:

| Clause | Assertion |
|:--|:--|
| A read resolves against the view committed at load | `a read during unload sees the view committed at load, not the live table` |
| A realm narrows what a context may resolve | `ctx-isolate gives two contexts the same binding for one realm` |
| Interception changes the metadata seen, not the binding | `ctx-intercept changes the metadata seen, not the binding resolved` |
| Load order is unconstrained | `a component activates when its dependency appears, in any declaration order` |

**A suite that passes without the sixth is not testing this contract.** It is the one an
implementation that mutates a shared table cannot pass.

## Testing an effect

```scheme
(test-group "an effect reverts"
  (let* ((ctx (root-context))
         (before (ctx-observable ctx))
         (revert (ctx-effect ctx
                             (lambda ()
                               (ctx-provide ctx 'x 1))
                             "provide-x")))
    (test-assert "key is present while loaded" (ctx-ref ctx 'x))
    (revert)
    (test-equal "table restored" before (ctx-observable ctx))))
```

`ctx-provide` returns the revert function that withdraws the binding; `ctx-effect` returns
the one that reverts the whole effect. **There is no separate withdraw or unload
operation** — both are the revert of the effect that performed the change.

`observable` is a test helper, not part of the contract. It reads the dependency keys and
their values. **The assertion is observational equivalence**, not byte equality: an
internal counter that moved is not a failure.

## Testing lifecycle

```scheme
(test-group "a dependent unloads before its provider"
  (let* ((ctx (root-context))
         (order '()))
    (let ((stop-counter (ctx-use ctx counter-component '()))
          (stop-reporter (ctx-use ctx reporter-component '())))
      (ctx-on-unload ctx 'counter (lambda () (set! order (cons 'counter order))))
      (ctx-on-unload ctx 'reporter (lambda () (set! order (cons 'reporter order))))
      (stop-counter)
      (test-equal "reporter first" '(counter reporter) order))))
```

`ctx-on-unload` is a test-only observation hook: it registers a callback run just before a
component's inverses. It is not part of the contract an implementation must expose to
users. The expected order is reporter before counter: the dependent stops before the
provider stops providing.

## Testing classification

```scheme
(test-group "classification reaches every dependent"
  (let* ((ctx (root-context))
         (seen '()))
    (ctx-use ctx a-component '())
    (ctx-use ctx b-component '())
    (ctx-on-classify ctx (lambda (name) (set! seen (cons name seen))))
    (ctx-provide ctx 'shared 1)
    (test-equal "both classified" '(b a) (sort seen symbol<?))))
```

`ctx-on-classify` is a test-only observation hook. It observes classification, it does not
perform it. **A component missed by
classification is invisible in behavior** — it simply never activates — so this assertion
is the only way to catch it.

## Testing commutation

Two effects writing distinct keys of one context must produce the same result in either
order. Write both orders and compare what an observer can see:

```scheme
(define (write-both order)
  (let ((ctx (root-context)))
    (for-each (lambda (k) (ctx-provide ctx k k))
              order)
    (observable ctx)))

(test-group "writes to distinct keys commute"
  (test-equal "same observable state"
    (write-both '(x y))
    (write-both '(y x))))
```

This fails on an implementation that mutates a shared table: the second write interferes
with the first, so the two orders leave different structures behind.

## Testing refusal

A refusal is a result, not an exception:

```scheme
(test-group "an undeclared read does not compile"
  (test-assert "expansion fails"
    (not (compiles? '(lambda (ctx) (ctx-ref ctx 'not-declared))))))
```

Where a key is dynamic, the unchecked form is used and the test asserts the runtime error:

```scheme
(test-assert "unknown key raises"
  (raises? (lambda () (ctx-ref/unchecked ctx 'absent))))
```

## The failures a suite must reproduce

An implementation is not finished until each of these is a passing test:

| Failure to reproduce | Test |
|:--|:--|
| A component activating before its dependency | Withhold the provider; assert the dependent stays waiting |
| A dependent reading a withdrawn key during its own unload | Assert the inverse succeeds and reads the key |
| An effect whose inverse runs in registration order | Register two, unload, assert reverse |
| A missed classification | Provide a key two components declare; assert both are classified |
| Concurrent writes corrupting the table | Derive twice, write distinct keys in both orders |
