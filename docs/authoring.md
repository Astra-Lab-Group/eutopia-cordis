# Authoring a component

English | [中文](authoring.zh.md)

How to write a component: the module shape, the effect body, how dependencies are
declared, and what the loaded lifecycle expects of you.

## Scope

This is a how-to. It assumes the contract in [Composition](composition.md) has been
read. It does not restate that contract and does not cover the loader's internals.

## The shape of a component

A component is a module exporting one value: a component definition.

```scheme
(define-module (eutopia clock)
  #:use-module (eutopia cordis)
  #:export (clock-component))

(define (clock-component ctx config)
  ;; the effect body
  ...)

(define clock-component*
  (component
    (name clock)
    (inject console)
    (body clock-component)))
```

| Part | Meaning |
|:--|:--|
| `name` | The identifier it registers under |
| `inject` | The dependency keys it needs before it activates |
| `body` | Called with `(ctx config)` when it activates |

**The body is called once per activation.** A reload calls it again. It must be safe to
call repeatedly.

## The effect body

The body receives the component's context and its configuration, and returns one of:

| Returns | Meaning |
|:--|:--|
| A procedure | The inverse; run when the component unloads |
| `#f` | Nothing to revert |
| A list of procedures | Several inverses, run in reverse order |

```scheme
(define (clock-component ctx config)
  (let ((timer (make-timer)))
    (start-timer! timer (config-interval config)
                  (lambda ()
                    ((ctx-ref ctx 'console) 'tick)))
    (lambda ()
      (stop-timer! timer))))
```

**Every modification goes through `ctx-effect`.** The body itself is run inside one, so
a body that registers multiple things may return them together; a body that registers
things later — from a timer, from a callback — must wrap each in its own `ctx-effect`.

```scheme
(define (watcher-component ctx config)
  (ctx-effect
    ctx
    (lambda ()
      (let ((handle (open-watch (config-path config))))
        (lambda () (close-watch handle))))
    "watch"))
```

## Declaring dependencies

Declared dependencies determine when the body runs. A component whose keys are not all
satisfied waits.

```scheme
(component
  (name rsi)
  (inject session llm judge)
  (body rsi-component))
```

**A key not listed here cannot be read.** `ctx-ref` is a macro that checks the key at
expansion time against this list; an undeclared read fails to compile.

When the key is only known at run time:

```scheme
(ctx-ref/unchecked ctx (dynamic-key))
```

The unchecked form is a deliberate waiver and reads as one at the call site.

## Configuration

Configuration arrives as the second argument, already evaluated. Its shape is the
component's own; there is no schema to declare separately.

```scheme
(define (clock-component ctx config)
  (let ((interval (config-ref config 'interval 1000)))
    ...))
```

**Reject what you cannot handle at construction.** An invalid configuration should fail
while building the component, not on the first tick.

## Reading a dependency

```scheme
(ctx-ref ctx 'session)
```

Reads resolve against **the view committed when this component loaded**. That view stays
valid through the component's own unload, so a body's inverse may still read what its
forward direction used.

## Providing a service

```scheme
(define (session-component ctx config)
  (let ((service (make-session-service config)))
    (ctx-provide ctx 'session service)))
```

`ctx-provide` is itself an effect: the binding is withdrawn when the component unloads,
and every component that declared `session` is reclassified at that moment.

**Providing twice under one key is an error.** A component that may be instantiated twice
must give each instance its own key or its own isolated realm.

## Isolation

Two instances of one component under the same key collide. Where two instances must
coexist, isolate the key:

```scheme
(define isolated (ctx-isolate ctx 'console 'clock-a))
(ctx-ref isolated 'console)
```

Two contexts giving the same realm identifier see the same binding; different realms see
independent ones.

## Lifecycle expectations

| Event | What your component sees |
|:--|:--|
| Activation | The body is called with all declared keys available |
| Reload | The old inverses ran, then the body is called again |
| Unload | The body's inverses run, in reverse order |
| Dependency lost | Unload begins; your declared keys remain readable from the committed view during it |

**Do not assume activation order.** Activation follows dependency satisfaction, not
declaration order.

**Do not hold state across activations.** A reload is a fresh activation; anything that
must survive belongs in a provided service, not in a module-level variable.

## A complete example

A component that provides a counter and one that consumes it.

```scheme
;; counter.scm
(define-module (eutopia counter)
  #:use-module (eutopia cordis)
  #:export (counter-component))

(define (counter-component ctx config)
  (let ((n (make-parameter 0)))
    (ctx-provide ctx 'counter
                 (lambda ()
                   (n (+ (n) 1))
                   (n)))))

(define counter-component*
  (component
    (name counter)
    (inject)
    (body counter-component)))
```

```scheme
;; reporter.scm
(define-module (eutopia reporter)
  #:use-module (eutopia cordis)
  #:export (reporter-component))

(define (reporter-component ctx config)
  (let ((log (make-log)))
    (ctx-effect
      ctx
      (lambda ()
        (let ((timer (make-timer)))
          (start-timer! timer 1000
                        (lambda ()
                          (log (format #f "counter: ~a" ((ctx-ref ctx 'counter))))))
          (lambda () (stop-timer! timer))))
      "reporter-timer")))

(define reporter-component*
  (component
    (name reporter)
    (inject counter)
    (body reporter-component)))
```

Loading both, `reporter` waits until `counter` provides `counter`. Unloading `counter`
first unloads `reporter`, which stops its timer, and only then withdraws the binding.

## What this document does not decide

- The loader's file layout and how a component's `name` resolves to a module: see the
  loader's own documentation.
- Concurrency inside a body: see [Concurrency](concurrency.md).
- How to test a component: see [Testing](testing.md).
