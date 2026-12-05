# Concurrency

English | [中文](concurrency.zh.md)

What may run concurrently, what the kernel guarantees about it, and what a component
author must do to stay inside that guarantee.

## Scope

This document fixes the concurrency model: the execution model, the ownership rule for a
context, and where blocking is permitted. It does not prescribe a scheduler
implementation.

## The model

**Context writes commute.** That is the whole requirement.

Two effects writing distinct keys of one parent produce the same result in either order.
Every guarantee in [Composition](composition.md) rests on this, and concurrency adds
nothing to it: a concurrent system is correct exactly when the interleaved effects would
also have been correct in either order.

## The execution model

| Layer | Model |
|:--|:--|
| Loading and unloading | Synchronous, one execution stream, in dependency order |
| An effect body | Synchronous; may block |
| Blocking work inside a body | A separate thread, joined before the body returns |
| Reading a context from another thread | Permitted, against the committed view |
| Writing a context from another thread | Not permitted |

**Loading is single-stream.** Component activation and unload happen in one stream, in
order. This is what makes the accumulator meaningful: it is a composite, built by one
sequence of registrations.

**Bodies may block.** A body that reads a pipe or waits for a child process blocks the
stream that called it. That is the intended behaviour: loading is not a hot path, and a
synchronous body keeps an effect's inverse and its forward direction in the same order.

**Concurrency is a body's own business.** A body that needs several children at once
starts threads, joins them, and returns. The kernel neither provides nor prevents this.

## The ownership rule

**A context is written by the stream that loaded it, and by no other.**

| Operation | Owner | Other streams |
|:--|:--|:--|
| `ctx-effect` | Permitted | Not permitted |
| `ctx-provide` | Permitted | Not permitted |
| `ctx-ref` | Permitted | Permitted, against the committed view |
| `ctx-child`, `ctx-isolate` | Permitted | Not permitted |

**Another stream reads the committed view, never the live table.** The view is committed
when the component's load begins and is immutable until its unload completes. An
immutable view is safe to read from any thread.

A thread that computes something for the context returns it to the owning stream, which
performs the write. The write is the only place a context changes.

## Why not a shared mutable table

A shared table whose concurrent writes are not synchronised does not merely produce wrong
values; in a garbage-collected runtime it corrupts the heap. On Guile 3.0 the failure is a
`SIGFPE` with no message and no recoverable state.

That is not a reason to add a lock everywhere. A lock turns two commuting writes into a
serialised pair, which preserves the result but destroys the concurrency the design was
built for. The representation avoids both: writes derive a new state rather than mutating
a shared one, so no lock is needed and the writes still commute.

## Blocking rules

| Situation | Rule |
|:--|:--|
| Waiting for a child process | Permitted in a body; the body blocks until it exits |
| Waiting on a channel or queue | Permitted; keep the wait bounded |
| Network IO | Permitted; supply a timeout |
| An unbounded wait in a load path | Not permitted — a load that never returns blocks every component behind it |

**A body must not wait indefinitely.** The kernel cannot preempt a blocked body; a load
that hangs is a load that never completes, and every component depending on it waits
forever.

Where a long wait is genuinely needed, the body starts a thread, returns its inverse
immediately, and lets the thread report later through a service the body provides.
Unloading still stops it, because the inverse is what does so.

## What a scheduler is not

**The kernel has no scheduler.** There is no fiber, no event loop, no work queue. A
component that wants one starts it and owns it, and its inverse stops it.

This keeps the kernel's semantics independent of any particular concurrency library: the
same contract holds whether the host runs one thread or many.

## What this document does not decide

- Whether a component uses threads, fibers or an event loop internally: its own choice.
- The thread pool's size, where a component uses one.
- How the loader parallelises independent activations: it does not; loading is
  single-stream.
