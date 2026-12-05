# Agent instructions

Read this before changing anything in this repository.

## Scope

This repository is the composition kernel. Its subject is dynamic-composition semantics
— contexts, effects, dependencies, lifecycle — and nothing about any application domain.

A component of the harness is documented in that component's own repository. When a
rule here and a rule there disagree about composition, this repository is authoritative.

## What this repository is

A design repository first. There is no implementation until a release in the roadmap
says there is; the two documents under `docs/` are the deliverable.

## Hard rules

1. **`docs/composition.md` is the contract.** It is what an implementation is held to
   and what its tests assert. A change to it changes what the implementation must do;
   make that change deliberately, not as a side effect of editing prose elsewhere.
2. **Every document is bilingual, with a pairing record.** `foo.md`, `foo.zh.md`,
   `foo.i18n.yaml`. After editing either side:
   `python3 scripts/verify-pairing.py --write`, then run the check and confirm it
   reports `OK`.
3. **The five invariants are not negotiable.** An implementation that satisfies four is
   not an implementation of this contract.
4. **No claim without a refutation condition.** If a sentence states that a design is
   better at something, the sentence next to it states what would show it is not.
5. **No private topology in committed content.** No internal hostnames, no fleet
   domains, no credential paths.

## Document rules

- Type first: reference states *what*, explanation states *why*, how-to states *steps*.
- Each document has a scope section stating what it fixes and at what granularity.
- Links, never copies. Two copies of one rule is a sync bug waiting.
- Mermaid for diagrams, never ASCII art. Tables beat diagrams when the content is
  enumerable.
- State conclusions. A document is read to be used, not to be shown the reasoning that
  produced it.

## Commits

- Signed; the identity is recorded in `AGENTS.local.md`.
- One subject per commit.
- The message states what became true, not what was edited.
