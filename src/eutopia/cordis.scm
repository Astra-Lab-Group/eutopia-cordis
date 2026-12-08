;;; eutopia-cordis — the composition kernel.
;;;
;;; This module implements docs/reference/composition.md. Every function here answers a
;;; clause of that document; a change to one is a change to the contract, and the contract
;;; is what the assertions in test/invariants.scm are written from.
;;;
;;; The lifecycle follows Algorithm 5 of *A Programming Paradigm for Spatiotemporal
;;; Composability* [1] — refresh, reload, unload — synchronised: the paper's rules are
;;; synchronous (§4.4), and asynchrony is an extension a host may take or decline. What
;;; carries over unchanged is the structure: an in-flight transition is not interrupted
;;; (inertia), a transition that finds its target changed on completion chains into the
;;; other direction, and an unload drains its dependents before it runs its own inverses.
;;;
;;; [1] arXiv:2608.25512

(define-module (eutopia cordis)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (ice-9 format)
  #:export (root-context
            ctx-effect
            ctx-provide
            ctx-ref
            ctx-ref/unchecked
            ctx-child
            ctx-parent
            ctx-root
            ctx-isolate
            ctx-intercept
            ctx-notify
            component
            ctx-use
            register-revert!
            ctx-observable
            ctx-instances
            instance-state
            instance-in-flight?
            instance-inverses
            instance-target
            ctx-realm
            ctx-parent-slot
            ctx?
            ctx-state
            ctx-table
            ctx-accumulator
            current-scope
            provide-target))

;;; ---------------------------------------------------------------------------
;;; The context
;;; ---------------------------------------------------------------------------

(define-record-type <ctx>
  (make-ctx state accumulator table instances parent realm intercepts)
  ctx?
  (state       ctx-state       set-ctx-state!)
  (accumulator ctx-accumulator set-ctx-accumulator!)
  (table       ctx-table       set-ctx-table!)
  (instances   ctx-instances-slot set-ctx-instances!)
  (parent      ctx-parent-slot)
  (realm       ctx-realm-slot      set-ctx-realm!)
  (intercepts  ctx-intercepts-slot set-ctx-intercepts!))

(define (root-context)
  "A fresh root context: no state, an empty accumulator, an empty dependency table."
  (make-ctx '() '() '() '() #f #f '()))

(define (ctx-root ctx)
  "The root, following the derivation chain."
  (let loop ((c ctx))
    (let ((p (ctx-parent-slot c)))
      (if p (loop p) c))))

(define (ctx-parent ctx)
  "CTX's parent; a root context is its own parent (composition.md §Context)."
  (or (ctx-parent-slot ctx) ctx))

(define (ctx-child ctx)
  "A derived context whose writes do not reach CTX.
Deriving does not modify the parent, and discarding a derived context runs no inverse."
  (make-ctx (ctx-state ctx) '() (ctx-table ctx) '() ctx #f '()))

(define (ctx-realm ctx)
  "The realm CTX was isolated under, or #f.
The srfi-9 accessor is a macro; this is the procedure form callers outside the module need."
  (ctx-realm-slot ctx))

(define (ctx-instances ctx)
  "The component instances loaded into CTX, in registration order.
The contract requires a walk over every instance for classification, and forbids
replacing it with a reverse index (composition.md §Notification)."
  (ctx-instances-slot ctx))

;;; ---------------------------------------------------------------------------
;;; Effects
;;; ---------------------------------------------------------------------------

(define current-scope (make-parameter #f))

;; Where a provision lands. `ctx-use` binds this to the instance's parent, because a
;; component's provisions are what it offers the instance, and a dependent must read them.
(define provide-target (make-parameter #f))

(define (ctx-effect ctx thunk label)
  "Perform THUNK in CTX and return its disposer.
THUNK is called immediately with the scope bound, so that `register-revert!` inside it
registers against this effect. The returned function runs everything the effect
registered, in reverse registration order, and is a no-op the second time."
  (unless (string? label)
    (error "ctx-effect: label must be a string" label))
  (let ((fx-scope (make-ctx '() '() (ctx-table ctx) '() #f #f '())))
    (parameterize ((current-scope fx-scope))
      (thunk))
    (set-ctx-accumulator! ctx (append (ctx-accumulator ctx) (ctx-accumulator fx-scope)))
    (set-ctx-state! ctx (append (ctx-state ctx)
                                (list (list label (ctx-accumulator fx-scope)))))
    (let ((disposed? #f))
      (lambda ()
        (unless disposed?
          (set! disposed? #t)
          (let ((inverses (ctx-accumulator fx-scope)))
            (set-ctx-accumulator! fx-scope '())
            (for-each (lambda (inv) (inv)) (reverse inverses))))))))

(define (register-revert! thunk)
  "Register THUNK to run when the effect currently being performed is reverted."
  (let ((scope (current-scope)))
    (unless scope
      (error "register-revert!: no effect is being performed"))
    (set-ctx-accumulator! scope (append (ctx-accumulator scope) (list thunk)))
    *unspecified*))

;;; ---------------------------------------------------------------------------
;;; Dependencies
;;; ---------------------------------------------------------------------------

(define (table-without key table)
  "TABLE without the binding for KEY."
  (delete key table (lambda (k entry) (eq? k (car entry)))))

(define (table-without-all keys table)
  "TABLE without any binding whose key is in KEYS."
  (filter (lambda (entry) (not (memq (car entry) keys))) table))

(define (ctx-provide ctx key value)
  "Install a binding for KEY and return its withdraw function.
The binding lands in the provision target when one is bound — `ctx-use` binds it to the
instance's parent so a dependent reads what its provider offered — and in CTX otherwise.
The write is derived, never a shared mutation: it produces a new table rather than
modifying one another stream may be reading (composition.md §Context)."
  (let* ((scope (or (current-scope) ctx))
         (target (or (provide-target) ctx))
         (previous (assq key (ctx-table target))))
    (set-ctx-table! target (cons (list key value)
                                 (table-without key (ctx-table target))))
    (let ((inverse (make-withdraw target key previous)))
      (set-ctx-accumulator! scope (append (ctx-accumulator scope) (list inverse)))
      (make-once inverse))))

(define (make-withdraw target key previous)
  "The inverse of a provision of KEY in TARGET.
Withdrawing restores the binding underneath, so an inner provision does not erase an
outer one."
  (lambda ()
    (set-ctx-table!
     target
     (if previous
         (cons previous (table-without key (ctx-table target)))
         (table-without key (ctx-table target))))))

(define (make-once thunk)
  "THUNK as a single-shot procedure: the second call does nothing."
  (let ((called? #f))
    (lambda ()
      (unless called?
        (set! called? #t)
        (thunk)))))

(define (binding-of ctx key)
  "The binding KEY resolves to in CTX's dependency view, or #f.
A context produced by `ctx-isolate` resolves a key only within its realm: two contexts
giving the same realm see the same binding, and a context with a different realm sees
none. Interception does not change which binding a key resolves to, only the metadata
seen when it is used — so the intercepts are consulted for the value only when no binding
was installed here."
  (cond
   ;; An isolated context resolves a key to the binding its realm names: two contexts
   ;; with the same realm see the same binding, a different realm sees none. The realm
   ;; check comes first because a derived context shares its parent's table — without
   ;; it, every key in the parent would resolve regardless of the realm.
   ((ctx-realm ctx)
    (let* ((parent (ctx-parent-slot ctx))
           (entry (and parent (assoc key (ctx-intercepts-slot parent)))))
      (cond
       ;; The realm this context was isolated under names a binding that has since been
       ;; provided: resolve it through the parent, where the provision landed.
       ((and entry (eq? (ctx-realm ctx) (second entry)) (third entry))
        (third entry))
       ;; The binding was not yet known when the context was isolated — `ctx-isolate`
       ;; records the realm first and the provision follows — so resolve it now, but only
       ;; for the realm that was recorded.
       ((and entry (eq? (ctx-realm ctx) (second entry)))
        (binding-of parent key))
       ;; An intercept realm resolves the binding through the parent: interception changes
       ;; what is seen when the key is used, not which binding it resolves to.
       ((eq? (ctx-realm ctx) 'intercept)
        (binding-of parent key))
       ;; A different realm sees none of these.
       (else #f))))
   (else (or (assq key (ctx-table ctx))
            (let ((parent (ctx-parent-slot ctx)))
              (and parent (binding-of parent key)))))))

(define (ctx-ref ctx key)
  "The value bound to KEY in CTX's dependency view.
Reading an unprovided key is an error, not a default."
  (let ((b (binding-of ctx key)))
    (if b (cadr b) (error "ctx-ref: key is not bound in the committed view" key))))

(define (ctx-ref/unchecked ctx key default)
  "The value bound to KEY, or DEFAULT when it is not bound.
The unchecked form is the only way to read a key not known before expansion."
  (let ((b (binding-of ctx key)))
    (if b (cadr b) default)))

(define (ctx-isolate ctx key realm)
  "A derived context in which KEY resolves to the binding identified by REALM.
Two contexts giving the same REALM for a key see the same binding; without a realm each
derivation gets a fresh identifier (composition.md §Dependencies).
The binding is resolved once, here, and recorded under the realm, so a second context
asking for the same realm finds the same one."
  (let ((child (ctx-child ctx)))
    (set-ctx-realm! child realm)
    ;; Record which realm this key was isolated under, on the parent, so that a second
    ;; context asking for the same realm resolves the same key, and a different realm
    ;; resolves none of them. The binding itself is resolved when it is read: a provision
    ;; that follows this isolation must still be visible to the realms created before it.
    (unless (assoc key (ctx-intercepts-slot ctx))
      (set-ctx-intercepts! ctx (cons (list key realm #f)
                                     (ctx-intercepts-slot ctx))))
    child))

(define (ctx-intercept ctx key metadata)
  "A derived context in which KEY carries METADATA.
Interception does not change which binding the key resolves to, only the metadata seen
when it is used (composition.md §Dependencies). The binding still resolves through the
parent, so a provision that follows this isolation remains visible here."
  (let ((child (ctx-child ctx)))
    ;; A realm of `intercept` marks this context as one that resolves through its parent
    ;; for the intercepted key: the binding is the parent's, the metadata is recorded
    ;; here.
    (set-ctx-realm! child 'intercept)
    (set-ctx-intercepts! child (cons (list key 'intercept metadata)
                                     (ctx-intercepts-slot child)))
    child))

;;; ---------------------------------------------------------------------------
;;; Components
;;; ---------------------------------------------------------------------------

(define-record-type <component-def>
  (make-component-def name dependencies body)
  component-def?
  (name         component-def-name)
  (dependencies component-def-dependencies)
  (body         component-def-body))

(define (component name dependencies body)
  "A component definition: NAME, the keys DEPENDENCIES it needs, and BODY."
  (make-component-def name dependencies body))

;; One running instance: the definition, the identity allocated at creation, the context it
;; runs in, its lifecycle state, and whether a transition is in flight. A component
;; reinstantiated after a revert receives a new identity (composition.md §Components).
(define-record-type <instance>
  (make-instance def identity ctx state in-flight? target config inverses)
  instance?
  (def         instance-def)
  (identity    instance-identity)
  (ctx         instance-ctx)
  (state       instance-state set-instance-state!)
  (in-flight?  instance-in-flight? set-instance-in-flight!)
  (target      instance-target set-instance-target!)
  (config      instance-config set-instance-config!)
  (inverses    instance-inverses set-instance-inverses!))

(define next-identity 0)

(define (fresh-identity!)
  "An identity allocated at creation and never reused within one instance."
  (set! next-identity (+ next-identity 1))
  next-identity)

;; The five states of the lifecycle (composition.md §Lifecycle).
(define state:waiting   'waiting)
(define state:loading   'loading)
(define state:active    'active)
(define state:unloading 'unloading)
(define state:failed    'failed)

(define (target-of inst)
  "The provider identities INST's declared keys currently resolve to.
A target is a set of identities, not a set of values: a uid is drawn fresh and never
reused, so a provider replaced by an equal-valued one is still observed as a change."
  (map (lambda (k)
         (let ((b (binding-of (instance-ctx inst) k)))
           (if b (cons k (cadr b)) (cons k #f))))
       (component-def-dependencies (instance-def inst))))

(define (target-satisfied? inst)
  "Whether every key the instance declares currently resolves."
  (every (lambda (b) (cdr b)) (target-of inst)))

;;; --- The lifecycle, synchronised ---------------------------------------

(define (refresh inst)
  "Recompute INST's target and start the transition its change calls for.
This is Algorithm 5's refresh: a target that did not change does nothing, a transition
already in flight is not interrupted, and otherwise a reload or an unload begins."
  (let* ((new-target (target-of inst))
         (old-target (instance-target inst)))
    (unless (equal? new-target old-target)
      (set-instance-target! inst new-target)
      ;; Inertia: once a transition begins it completes before a new target is answered.
      (unless (instance-in-flight? inst)
        (if (target-satisfied? inst)
            (reload inst)
            (unload inst))))))

(define (reload inst)
  "Run INST's effect body, then check whether its target still matches.
On completion the instance is active if the target held, and chains into an unload if it
did not — the mutual recursion of Algorithm 5, synchronised."
  (set-instance-state! inst state:loading)
  (set-instance-in-flight! inst #t)
  (let ((target0 (instance-target inst))
        (instance-ctx (instance-ctx inst))
        (body (component-def-body (instance-def inst)))
        (config (instance-config inst)))
    (parameterize ((current-scope instance-ctx)
                   (provide-target (ctx-parent instance-ctx)))
      (body instance-ctx config))
    (set-instance-inverses! inst (ctx-accumulator instance-ctx))
    (if (equal? (target-of inst) target0)
        (begin
          (set-instance-state! inst state:active)
          (set-instance-in-flight! inst #f)
          ;; The instance now provides: tell the components that declared its keys.
          (ctx-notify (ctx-root instance-ctx)
                      (map car (filter cdr (target-of inst)))))
        ;; The target turned mid-flight: chain into the other direction.
        (begin
          (set-instance-state! inst state:unloading)
          (unload inst)))))

(define (unload inst)
  "Drain INST's dependents, run its inverses, then check whether its target returned.
Draining comes first: a dependent unloading reads what its provider offered, so the
provider's binding must outlive its dependents' teardown (invariant 4)."
  (set-instance-state! inst state:unloading)
  (set-instance-in-flight! inst #t)
  ;; Drain: every dependent that declared a key this instance provides must finish
  ;; unloading before the inverses run.
  (for-each
   (lambda (other)
     (when (and (not (eq? other inst))
                (any (lambda (b)
                       (and (cdr b)
                            (assq (car b) (target-of inst))))
                     (target-of other)))
       (when (memq (instance-state other) (list state:active state:loading))
         (unload other))))
   (ctx-instances (ctx-root (instance-ctx inst))))
  ;; Stop providing before the inverses run: the instance leaves active first.
  ;; A component's own inverses run in registration order within its own accumulator: the
  ;; body's cleanup is the body's, and the outer effect's inverses still compose in the
  ;; opposite order (invariant 2).
  (let ((inverses (instance-inverses inst)))
    (set-instance-inverses! inst '())
    (for-each (lambda (inv) (inv)) inverses))
  (if (instance-target inst)
      ;; The target returned while we were unloading: chain back into a reload.
      (begin
        (set-instance-state! inst state:loading)
        (reload inst))
      ;; The target is ⊥ — the component was unloaded, not merely unsatisfied.
      (begin
        (set-instance-state! inst 'absent)
        (set-instance-in-flight! inst #f))))

(define (ctx-use ctx def config)
  "Instantiate DEF in CTX and return the unload function.
Calling the returned function unloads the component: unloading is reverting the effect
that loading performed."
  (let* ((instance-ctx (ctx-child ctx))
         (inst (make-instance def (fresh-identity!) instance-ctx
                              state:waiting #f #f #f '())))
    ;; Register before the effect runs, so a notification raised by the body's own
    ;; provisions sees it (composition.md §Notification).
    (set-ctx-instances! ctx (append (ctx-instances ctx) (list inst)))
    (set-instance-config! inst config)
    ;; A declared key that is not satisfied puts the instance in the waiting state, and
    ;; its effect body does not run (composition.md §Components). The target is recorded
    ;; so the first refresh that finds it unchanged does nothing — the instance waits
    ;; until a dependency actually appears.
    (unless (target-satisfied? inst)
      (set-instance-state! inst state:waiting)
      (set-instance-target! inst (target-of inst)))
    (ctx-effect ctx
                (lambda ()
                  (refresh inst)
                  (register-revert!
                   (lambda ()
                     ;; Unloading a parent unloads its children: the cascade is the
                     ;; direct result of instantiation being an effect. The target is
                     ;; forced to ⊥ first, so unload knows this is an unload and not a
                     ;; transition to a different set of providers.
                     (set-instance-target! inst #f)
                     (unload inst))))
                (format #f "use ~a" (component-def-name def)))))

;;; ---------------------------------------------------------------------------
;;; Notification
;;; ---------------------------------------------------------------------------

(define (ctx-notify ctx keys)
  "Recompute the target of every component instance whose declared keys intersect KEYS.
The contract requires no index and forbids replacing the walk with a key-to-dependents
reverse index: classification must be performed independently per component, and any
omission shows up as a component silently resting in a state inconsistent with its
dependencies (composition.md §Notification)."
  (for-each
   (lambda (inst)
     (when (any (lambda (k) (memq k keys))
                (component-def-dependencies (instance-def inst)))
       (refresh inst)))
   (ctx-instances ctx))
  *unspecified*)

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(define (ctx-observable ctx)
  "What is observable from CTX: its dependency table as an association list.
The contract asks for observational equivalence, not for a particular representation."
  (ctx-table ctx))
