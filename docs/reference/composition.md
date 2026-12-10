# Composition

English | [中文](composition.zh.md)

`eutopia-cordis` 的 contract: what a context is, how an effect is registered and reverted,
how a dependency resolves, and what drives a component's lifecycle. This document is the
criterion an implementation is held to; its basis is in
[Design rationale](../explanation/design-rationale.md).

## Scope

This document fixes the kernel's structure down to abstract data types and the
preconditions and postconditions of their operations. It does not prescribe a data
representation, a memory policy or a scheduling strategy, and it does not cover the
component loader's configuration reconciliation — that is a separate subject.

One numerical boundary: "component count" here means the number of live component
instances in one instance. It is not a scale promise; it is used only where a
complexity statement depends on it.

## Terms

| Term | Means | Does not mean |
|:--|:--|:--|
| context | A recursive structure carrying current state, an accumulator and a dependency table | A process, a session |
| effect | A function from a context to "a context and an inverse" | Any observable change |
| accumulator | The composite of the inverses of effects performed so far; applying it recovers | A cleanup hook that may be skipped |
| dependency key | A name bound to a value | A file, a module |
| component | A running instance with a dependency specification and an effect body | A source file, a package |
| provider | The component instance that installed a binding for a key | The value itself |

## Context

A context is a recursive type:

```math
Γ∞ ≔ μΓ. Γ × (Γ → Γ) × Σ
```

Three projections:

| Projection | Meaning |
|:--|:--|
| Current state | What this level is now |
| Accumulator | How this level's effects are reverted |
| Dependency table | What this level can see |

**Derived context.** A child context derives from its parent: it shares the parent's
dependency table and stores only the entries it adjusts. Deriving does not modify the
parent, and discarding a derived context runs no inverse.

| Operation | Precondition | Postcondition |
|:--|:--|:--|
| `(ctx-child ctx)` | None | Returns a derived context sharing `ctx`'s dependency table |
| `(ctx-parent ctx)` | `ctx` is derived | Returns its parent; a root context is its own parent |
| `(ctx-root ctx)` | None | Returns the root, following the derivation chain |

**A derived context's lifetime is shorter than its parent's.** A derived context is
collected by its parent's accumulator; no derived context outlives its parent.

**Writing a context is a derived write, never a shared mutation.** A write produces a
derived context carrying the change; it does not modify a structure another execution
stream may be reading. Two writes to one parent therefore commute — each derives its own
child, and merging two children is order-independent for distinct keys.

This is a requirement on the representation, not an implementation convenience. A shared
mutable table makes two writes to different keys interfere, and interference is precisely
what removes the guarantee that the effects of distinct components interleave without
disturbing one another.

## Effects

An effect is:

```math
𝔈Γ : Γ → Γ × (Γ → Γ)
```

Given a context, it returns the modified context and its inverse.

```scheme
(ctx-effect ctx thunk label)
```

`thunk` is called immediately. It returns an effect value: the modified context and the
inverse function.

| Precondition | Postcondition |
|:--|:--|
| `ctx` does not derive from a discarded context | `thunk` has been called; the returned inverse is composed into `ctx`'s accumulator |
| `label` is a string | The effect appears in `(ctx-effects ctx)`, in registration order |

**Inverses compose in the opposite order.** Registering `e1` then `e2` leaves the
accumulator as `g1 ∘ g2`, not `g2 ∘ g1`. `e2` may depend on state `e1` established, so
recovery must undo `e2` first.

**Reverting is idempotent.** Reverting the same effect twice is a no-op the second time.

**No effect lacks an inverse.** The kernel accepts no effect that modifies without
returning an inverse. An operation that cannot be physically undone — writing a log,
sending a message — must have an inverse that restores the observable state: after it,
no finite test over the key's operations distinguishes the two states.

## Dependencies

The dependency table is a partial function from keys to bindings. A binding carries a
value and **is installed by a component instance**.

```scheme
(ctx-provide ctx key value)
```

| Precondition | Postcondition |
|:--|:--|
| `key` is not provided in the current context | The binding is installed, provided by the caller's component instance; a revert function is returned |
| `key` is already provided | Error; no state changes |

Provision is itself an effect: its inverse withdraws the binding.

```scheme
(ctx-ref ctx key)
```

Reading resolves against **the dependency view committed when the component loaded**, not
against the current table.

| Precondition | Postcondition |
|:--|:--|
| `key` is bound in the committed view | Returns that binding |
| `key` is not in that view | Error |
| The component is active or unloading | The read succeeds: the view is valid for the whole loaded period, until unloading completes |
| The component no longer exists | Not callable |

**Reading the view rather than the table is what lets an unload use its dependencies.** A
dependent's unload may be triggered by its provider leaving the active state, and it still
needs the binding to finish its own cleanup. A read sensitive to the current provider's
state would make that cleanup impossible.

The view is committed once when a component's load begins and discarded when its unload
completes.

**The read is checked at expansion time.** `ctx-ref` is a macro. It checks the key against
the current component's declared dependency set when it expands; reading an undeclared key
is a compile-time error.

```scheme
(ctx-ref/unchecked ctx key)
```

| Precondition | Postcondition |
|:--|:--|
| `key` is a string or symbol computed at run time | Returns the binding, with no check against the declared set |
| `key` is not bound in the committed view | Error, as for `ctx-ref` |

**The unchecked form is the only way to read a key not known before expansion.** Its
presence at a call site marks a deliberate waiver: a reader sees that the check was
skipped, and a search for the form lists every such place.

```scheme
(ctx-isolate ctx key realm)
```

Returns a derived context in which `key` resolves to the binding identified by `realm`.
Two contexts giving the same `realm` for a key see the same binding; without a realm each
derivation gets a fresh identifier.

```scheme
(ctx-intercept ctx key metadata)
```

Returns a derived context in which the key carries metadata. Interception does not change
which binding the key resolves to, only the metadata seen when it is used.

## Components

A component is a running instance made of three parts:

| Part | Meaning |
|:--|:--|
| Dependency specification | Which keys it needs |
| Effect body | What it does; produces effects when executed |
| Context | The derived context it runs in |

```scheme
(ctx-use ctx component config)
```

| Precondition | Postcondition |
|:--|:--|
| `ctx` belongs to an active component | An effect is performed on the parent, and **the effect's revert function is returned**. Its forward direction starts the child's lifecycle; its inverse sets the child's target to absent and triggers unload |
| Some declared key is not currently satisfied | The child instance is created in the waiting state; its effect body does not run |

**Calling the returned function unloads the component.** There is no separate unload
operation: unloading is reverting the effect that loading performed, exactly as withdrawing
a binding is reverting the effect that providing it performed.

**A consequence: unloading a parent unloads all its children.** The cascade is the direct
result of instantiation being an effect, not a separately implemented rule.

### The effect body

**The kernel calls the body with two arguments: the instance's context and the instance's
configuration.**

```scheme
(component 'eutopia-token-meter '() meter-effect-body)
;; the kernel calls (meter-effect-body instance-ctx config)
```

| Argument | What it is |
|:--|:--|
| context | The instance's derived context. Provision lands in its parent, which is why a dependent reads what its provider offered |
| config | The row's configuration, as the composition produced it |

**The body registers its effects and returns.** It does not run the component's work: a
component whose body loops is a component that never becomes active, because the body's
return is what ends the `loading` state.

**A body that raises leaves the instance in `failed`.** The contract does not retry, and the
inverse of whatever the body registered before raising still runs.

### What a component provides

**A key is bound to a service: a value a consumer reads through the context, not a module it
imports.**

```scheme
;; inside the effect body
(ctx-provide ctx 'eutopia-token-meter (meter-service meter))

;; a consumer
((service-ref (ctx-ref ctx 'eutopia-token-meter) 'pressure) session)
```

**The key names the component, not an operation.** A component publishes one key; what a
consumer may call is decided by that key's value, and the component states it.

**A service is a keyed set of procedures.** A consumer asks for an operation by name, and an
operation the service does not carry is an error at the call site rather than a `#f` the
caller discovers later.

**Why the key is not the module.** A module is loadable; a service is readable. A consumer
that imported the module would hold the implementation, so two modules providing the same
key could not be swapped without the consumer changing. Reading through the context is what
makes a component replaceable while a consumer keeps running.

**A component's state lives in its effect, not in its module.** A module-level variable is
shared by every instance of that module, so two loads in two contexts would share it and the
second would not be a second instance. State created inside the body belongs to that
instance and dies with it.

**A component's identity** is allocated at creation and not reused within one instance. A
component reinstantiated after a revert receives a new identity.

## Lifecycle

A component instance's states:

```
waiting → loading → active → unloading → absent
                 ↘ failed ↗
```

| State | Meaning | Provides service |
|:--|:--|:--|
| waiting | Dependencies not yet satisfied | No |
| loading | The effect body is running | No |
| active | The effect body has completed | Yes |
| unloading | Inverses are running | No |
| failed | The effect body or construction raised | No |

**Target state.** A component's target is decided by the provider identities that its
declared keys currently resolve to. A target is a set of identities, not a set of values.

| Condition | Action |
|:--|:--|
| Target satisfied, currently waiting | Enter loading; run the effect body |
| Target unsatisfied, currently active | Enter unloading; apply the accumulator |
| Target satisfied, currently active, and different from last time | Enter unloading; reload when complete |
| Target unchanged | Nothing |

**Transitions are inertial.** Once loading or unloading begins, that transition completes
before a new target state is answered. A transition whose target changes mid-flight
rechecks the target on completion and chains into the other direction if they differ. Two
transitions never interleave.

**Unload order is explicit.** A provider entering unloading stops being readable
immediately; it waits for every dependent component to finish unloading before running its
own inverses.

**Load order is unconstrained.** A component's declaration order does not affect the
result; it activates when its dependencies appear.

## Notification

**Every change to the dependency table is classified against every component's
specification, once.**

```scheme
(ctx-notify ctx keys)
```

| Precondition | Postcondition |
|:--|:--|
| `keys` is the set of changed keys | For every component instance: if its declared keys intersect `keys`, recompute its target; a changed target triggers a transition |

**The implementation walks every component instance.** The contract requires no index and
**forbids** replacing the walk with a "key → dependents" reverse index: classification must
be performed independently per component, and any omission shows up as a component
silently resting in a state inconsistent with its dependencies.

Complexity: one notification takes time proportional to the number of component instances.
The contract allows this because an instance's component count is in the tens.

## Recovery semantics

**Recovery is observational equivalence, not exact rollback.**

After applying the accumulator to a context, the resulting state is indistinguishable from
the initial state to **any observer**. An observer is given the context's dependencies and
the operations available at each key; two states are equivalent when no finite test built
from those operations distinguishes them.

| Statement | Meaning |
|:--|:--|
| After the accumulator, each key's binding set is restored | Keys provided are no longer provided; keys withdrawn are no longer missing |
| After the accumulator, each key's value is observationally equivalent | Byte-identical is not required |
| Applying the accumulator twice equals applying it once | Idempotent |

**Unobservable residue is permitted.** An allocator does not restore the heap layout; a
generated name is not reclaimed. A violation is: a withdrawn binding still readable, or an
observer able to build a test that distinguishes before from after.

## Invariants

Six, holding at every moment. They are the implementation's criterion and the assertions
tests are written from.

1. **No effect lacks an inverse.** Every change to a context can be reverted by the
   accumulator.
2. **Inverses compose in the reverse of registration order.**
3. **Every component instance has its own accumulator.** Reverting one instance does not
   affect its siblings.
4. **Unloading stops provision before running inverses.** A provider's binding is
   unreadable the moment it enters unloading.
5. **Classification is complete.** Every dependency-table change is classified once by
   every affected component; no component is skipped.
6. **Writes to a context commute.** Two effects writing distinct keys of the same parent
   can be performed in either order with the same result.
