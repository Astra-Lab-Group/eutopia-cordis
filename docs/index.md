# eutopia-cordis

English | [中文](index.zh.md)

The composition kernel: contexts, revertible effects, reactive dependencies.

`eutopia-cordis` provides the dynamic-composition semantics that Eutopia and its plugins
are assembled on. It prescribes no application domain.

## Start here

| If you want to | Read |
|:--|:--|
| Understand what the component guarantees | [Reference: composition](reference/composition.md) |
| Write a component | [How-to: authoring](howto/authoring.md) |
| Know what may run concurrently | [Reference: concurrency](reference/concurrency.md) |
| Test an implementation | [How-to: testing](howto/testing.md) |
| Understand why each rule exists | [Explanation: design rationale](explanation/design-rationale.md) |

## Structure

| Directory | Holds |
|:--|:--|
| `reference/` | What the component is: types, operations, preconditions, invariants |
| `howto/` | Tasks: writing a component, testing an implementation |
| `explanation/` | Why the rules are what they are, and what each costs |
