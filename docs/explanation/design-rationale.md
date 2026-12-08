# Design rationale

English | [中文](design-rationale.zh.md)

Why `eutopia-cordis` is constructed the way it is. This document states the basis for
each rule and the cost the rule carries; the rules themselves are in
[Composition](../reference/composition.md).

## Scope

This document justifies three mechanisms: the revertibility of effects, the reactivity
of dependencies, and their unification. It fixes the "why this construction" level and
does not descend to interface signatures.

## This implements a model, not a product

`eutopia-cordis` implements the model formalised in *A Programming Paradigm for
Spatiotemporal Composability* [1]. That model separates dynamic composition into two
orthogonal dimensions:

- **Temporal composability**: when a component is removed, its side effects on the
  shared environment can be completely reverted.
- **Spatial composability**: a component declares what it depends on, and the system
  activates and deactivates it as those dependencies arrive and leave.

Each becomes a **local guarantee on one component**. Carrying a local guarantee to a
whole system needs a third mechanism: unify effects and dependencies into one context and
mediate every interaction through it.

**These three tiers are what this component builds.** They are not a framework's
organising convention but a construction with a metatheory: local guarantees compose into
a global one, provided the mediation discipline is kept.

## An effect is a pair of functions, not a callback

An effect is modelled as:

```math
𝔈Γ : Γ → Γ × (Γ → Γ)
```

Given a context, an effect returns **the modified context** and **its inverse**.

**Why the shape matters.** Writing an effect as "do something, then return an undo
function" yields a workable mechanism but loses its algebraic structure:

- Effects form a monoid under composition (closure, associativity, identity)
- Inverses compose in the **reverse** order
- Hence "the inverses so far" is itself an accumulable quantity

Together, these let a context carry an **accumulator**: it holds the composite of every
inverse performed so far. Reverting is not walking a stack; it is applying the
accumulator.

**The difference is not stylistic.** With an accumulator, tracking an effect is a
**monoid homomorphism** from effect pairs to context transformations: tracking one at a
time agrees with tracking their composite at once. Without it, each must be maintained
individually, and the correctness of that maintenance depends on every implementation
getting it right.

**Cost.** Every effect must explicitly modify the context and return a new one, rather
than "do something and give me an undo". Writing an effect is more verbose than writing a
callback, and requires the author to think in context transformations rather than in
tasks.

The conclusion it buys is the one this kernel exists for: the effects of distinct
components interleave without disturbing one another.

## Recovery reaches observational equivalence, and the model says so

Exact recovery is impossible, and the model does not conceal it.

`free` returns a block to the allocator without restoring the heap layout that preceded
`malloc`; a generated name, once discarded, is replaced by a fresh one rather than
restored. Such differences cannot be eliminated physically.

So "reverting an effect" means: **the state after reverting is indistinguishable from the
initial state to any observer**. An observer is given the context's dependencies and the
operations available at each key; two states are equivalent when no test built from those
operations distinguishes them.

**The mechanism is complete in principle and necessarily leaves residue in practice.** The
residue takes three forms in the contract:

- No claim of exact recovery is made to make a test pass
- Tests assert **observational indistinguishability**, not byte equality
- An unobservable trace left by an unload is the model's normal cost, not a bug

## Dependency resolution walks; that is the contract, not an optimisation

After every dependency-set change, the system must re-evaluate **every** component that
declares the changed key.

**Why not maintain a reverse index.** A reverse index looks like the obvious optimisation:
record "who depends on this key" and recompute only those. Its problem is not the extra
state but that **it changes the completeness of classification**.

The model requires every context change to be classified as activating, deactivating or
neutral, and classification is performed independently against **each component's**
declaration. A reverse index equals the walk only while the index is perfectly correct;
one missed entry means that component's change is never classified, and it silently rests
in a state inconsistent with the current context.

**The walk's property is constructive**: iterating all components is the direct
implementation of "every component is classified", depending on no additional state. The
cost is that each change takes time proportional to the component count.

**Cost.** As the component count grows, loading and hot reload grow linearly. An
instance's component count is in the tens and changes concentrate at load time, so the
cost is negligible; an instance with hundreds of components would make it non-negligible.

Between "a classification might be missed" and "cost grows with scale", the former is a
class of failure no test finds; the latter is measurable and can be deferred.

## Change is decided by provider identity, not by value

Whether a component reloads after a dependency change depends on **which component
instance currently provides** its declared keys, not on whether the values are equal.

Each component instance takes an identifier at creation that is never reused. The system
assembles "the provider identifier each declared key currently resolves to" into a
component's target state. A target differing from the previous one reloads; an unchanged
one does nothing.

**Why provider rather than value.** If a provider overwrites its own binding in place, no
dependent is disturbed — the provider did not change. That is correct: a dependent declared
"I need this key", not "I need this value". Making a replacement propagate requires
withdrawing the binding and providing it afresh, which changes the provider identity.

**This removes a whole class of comparison problems.** No deep value comparison, no
serialisation, no cycle handling. One identifier comparison suffices, and it cannot
mistake "a different provider with an equal value" for no change.

**Cost.** Updating a shared mutable object in place does not notify dependents. Shared
state that must make dependents aware of a change goes through withdrawal and
re-provision, not in-place mutation.

## A component's instantiation is itself an effect

Instantiating a component is not registering an object in the kernel; it is **performing
an effect on the parent**:

- Forward: starts the child's lifecycle
- Inverse: sets the child's target to absent, triggering its unload

One property then requires no extra mechanism: **unloading a parent unloads all its
children**. The cascade follows from instantiation being a revertible effect.

**Why this matters.** Without it, "the parent unloaded but the child is still running" is
a case that must be handled explicitly, and every such rule is a branch that can be
missed. Reducing it to effect composition reduces it to something already guaranteed.

## Isolation and interception derive a context rather than modifying one

A key may be redirected to an independent binding (isolation) or carry cross-cutting
metadata (interception). Neither modifies the shared table; each produces a **derived
context** whose entry for that key differs, and reverting is discarding the derived
context.

**Why not in-place modification with an inverse.** The derived structure makes reverting
free — no inverse to run, no state to restore, only the derived context to collect.
In-place modification would require a precise inverse for every isolation and
interception, which is exactly the per-instance maintenance burden named earlier.

**This carries a constraint**: a derived context must outlive neither its parent nor its
parent's accumulator. That is the same rule as reverse-order unwinding, seen from the
other side.

## Effects and dependency reads happen in one context

The model defines a context as a recursive triple: current state, accumulator, dependency
table. Three projections answer three questions: what this level is now, how this level's
effects are reverted, what this level can see.

The unit of recursion is **the component instance, not the context level**: each
component holds its own accumulator and runs in a derived context. A derived context shares
its parent's table and stores only differences for the keys it adjusts. An instance's
component count therefore determines the number of components, not the number of table
copies.

**Putting the dependency table in the same structure**, rather than in a side registry, is
what distinguishes this design from an ordinary dependency-injection container:

- Provision and withdrawal are effects, and therefore inherit the revert guarantee
- One context change can alter state and dependencies together, and one accumulator
  collects both
- Every component interaction passes through this structure; there is no second entrance

**Cost.** Any shared state a component holds must be expressed as a dependency key, not a
module-level variable. Sharing a counter, a connection pool or a cache becomes indirect:
a key must be named and its dependents declared. Each component instance additionally
carries one record and one derived context.

The alternative — components holding shared mutable state directly — opens an unguarded gap
in the revert guarantee, and once such a gap exists recovery is no longer structural. A
derived context shares its parent's table, so the overhead is one thin wrapper, not a full
copy.

## Dependency reads are checked at expansion time

The model gives every dependency key a **value type**: a type family from keys to types.
Reading a key is therefore safe at the type level — reading an absent key is ill-typed.

**Guile has no static types, but this need not be left to run time.**

A component's dependency specification is static. So "this component read a key it did
not declare" can be decided **before evaluation**: check every dependency read in the
component body against its declared set. That is not type checking; it is scope checking,
and scope checking needs no type system.

The rule is therefore: **a dependency read goes through a macro that checks the key
against the current component's declared set at expansion time. Reading an undeclared key
is a compile-time error.**

Two results follow directly:

- An illegal read never enters a running instance, so it cannot fail only under a
  particular combination of dependencies
- A dependency read resolves at expansion into an ordinary lookup; no resolution rule
  exists at run time

**Cost.** Dependency reads must be written in macro form; a key known only at run time
cannot be checked and must go through an explicit, marked unchecked entry. That entry
exists deliberately: it makes "checking is waived here" a searchable fact rather than an
assumption that it does not happen.

Checks remaining at run time cover two cases only: dynamic keys, and reads whose
provider's state changes.

## References

[1] Yifan Shi, Wei Zhang, Tianyi Cui. *A Programming Paradigm for Spatiotemporal
Composability*. arXiv:2608.25512 [cs.PL], 2026. <https://arxiv.org/abs/2608.25512>
— the paper `eutopia-cordis` implements: revertible effects for temporal composability,
reactive coeffects for spatial composability, and the context paradigm that mediates both
through one context type.
