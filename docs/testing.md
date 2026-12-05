# Testing

English | [中文](testing.zh.md)

How to test an implementation of this contract: what the invariants assert, and what a
test suite must be able to show.

## Scope

This is a how-to. It covers the assertions the contract requires, the shapes those
assertions take, and the failures a suite must be able to reproduce. It does not
prescribe a test framework.

## What a suite must prove

Six invariants from [Composition](composition.md), each with an assertion:

| Invariant | Assertion |
|:--|:--|
| No effect lacks an inverse | After unload, the context's dependency table equals the pre-load one |
| Inverses compose in reverse | Two registered effects run their inverses in the opposite order |
| Each instance has its own accumulator | Unloading one of two siblings leaves the other's state intact |
| Unload stops provision first | A dependent's inverse can read the key; a fresh component cannot |
| Classification is complete | Every component declaring a changed key is reclassified exactly once |
| Writes commute | Two writes to distinct keys produce the same table in either order |

**A suite that passes without the sixth is not testing this contract.** It is the one a
shared-mutable-table implementation fails, and it fails by corrupting memory rather than
by returning a wrong value.

## Testing an effect

```scheme
(test-group "an effect reverts"
  (let* ((ctx (root-context))
         (before (ctx-snapshot ctx)))
    (ctx-effect ctx
                (lambda ()
                  (ctx-provide ctx 'x 1)
                  (lambda () (ctx-withdraw ctx 'x)))
                "provide-x")
    (test-assert "key is present while loaded" (ctx-ref ctx 'x))
    (ctx-unload! ctx)
    (test-equal "table restored" before (ctx-snapshot ctx))))
```

`ctx-snapshot` returns the observable table — the dependency keys and their values — not
the internal representation. **The assertion is observational equivalence**, not byte
equality: an internal counter that moved is not a failure.

## Testing lifecycle

```scheme
(test-group "a dependent unloads before its provider"
  (let* ((ctx (root-context))
         (order '()))
    (ctx-use ctx counter-component '())
    (ctx-use ctx reporter-component '())
    (ctx-on-unload ctx 'counter (lambda () (set! order (cons 'counter order))))
    (ctx-on-unload ctx 'reporter (lambda () (set! order (cons 'reporter order))))
    (ctx-unload! ctx)
    (test-equal "reporter first" '(counter reporter) order)))
```

`ctx-on-unload` registers a callback run just before a component's inverses, used only by
tests. The expected order is reporter before counter: the dependent stops before the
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

`ctx-on-classify` observes classification, it does not perform it. **A component missed by
classification is invisible in behavior** — it simply never activates — so this assertion
is the only way to catch it.

## Testing commutation

```scheme
(test-group "writes to distinct keys commute"
  (let* ((ctx (root-context))
         (a (derive ctx))
         (b (derive ctx)))
    (ctx-provide a 'x 1)
    (ctx-provide b 'y 2)
    (test-equal "same table either way"
      (ctx-snapshot (merge a b))
      (ctx-snapshot (merge b a)))))
```

This test fails on an implementation that mutates a shared table, because both derives
would have written into the same structure.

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

## What this document does not decide

- The test framework: any that can express the assertions above.
- The internal representation inspected by `ctx-snapshot`: it is defined as the
  observable table, so the representation does not appear in the test.
- Performance assertions: not part of the contract.
