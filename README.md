# eutopia-cordis

English | [中文](README.zh.md)

> The composition kernel: contexts, revertible effects, reactive dependencies.

[![Licence](https://badgen.net/github/license/Astra-Lab-Group/eutopia-cordis)](LICENSE)
[![Stars](https://badgen.net/github/stars/Astra-Lab-Group/eutopia-cordis)](https://github.com/Astra-Lab-Group/eutopia-cordis)
[![Last commit](https://badgen.net/github/last-commit/Astra-Lab-Group/eutopia-cordis)](https://github.com/Astra-Lab-Group/eutopia-cordis)
[![Docs](https://img.shields.io/badge/docs-astra--lab--group.github.io-blue)](https://astra-lab-group.github.io/eutopia-cordis/)

`eutopia-cordis` provides the dynamic-composition semantics that Eutopia and its
plugins are assembled on. It prescribes no application domain: its subject is the
semantics itself.

## What it provides

Three mechanisms, each with a guarantee that holds locally to one component and
composes across a system:

| Mechanism | Guarantee |
|:--|:--|
| Revertible effects | A component's modifications to the context can be completely undone when it is removed |
| Reactive dependencies | A component activates when what it declares becomes available, and deactivates when it is withdrawn |
| A single context | Every effect and every dependency read passes through one structure, so neither escapes tracking |

The argument for these mechanisms, and what each costs, is in
[Design rationale](docs/explanation/design-rationale.md). The contract an implementation is held
to is in [Composition](docs/reference/composition.md).

## Documentation

Organised by type: `reference/` states what the component is, `howto/` states tasks,
`explanation/` states why.

| Document | Type | Answers |
|:--|:--|:--|
| [Composition](docs/reference/composition.md) | reference | the context type, the effect primitive, dependency resolution, component lifecycle |
| [Concurrency](docs/reference/concurrency.md) | reference | what may run concurrently, context ownership, where blocking is permitted |
| [Authoring](docs/howto/authoring.md) | how-to | write a component: module shape, effect body, dependency declaration |
| [Testing](docs/howto/testing.md) | how-to | the assertions the contract requires and the failures a suite must reproduce |
| [Design rationale](docs/explanation/design-rationale.md) | explanation | why each rule is what it is, and what it costs |

## Status

Design. There is no implementation yet; the documents above are the deliverable until
the first release. The rules they state are the acceptance criteria for that release.

## Licence

AGPL-3.0-or-later. See [LICENSE](LICENSE).
