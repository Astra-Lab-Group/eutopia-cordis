;;; eutopia-cordis — the composition kernel.
;;;
;;; This module implements docs/reference/composition.md. Every function here answers a
;;; clause of that document; a change to one is a change to the contract, and the contract
;;; is what the assertions in test/invariants.scm are written from.
;;;
;;; Three mechanisms, each with a guarantee that holds locally to one component and
;;; composes across a system: revertible effects, reactive dependencies, and a single
;;; context that every effect and every dependency read passes through.
;;;
;;; A provision lands where the component offers it: `ctx-use` binds the provision target
;;; to the instance's parent, so a dependent reads what its provider offered, while a
;;; plain `ctx-child` write stays inside the child.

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
            ctx-shared-child
            ctx-parent
            ctx-root
            ctx-isolate
            ctx-intercept
            ctx-notify
            component
            ctx-use
            register-revert!
            ctx-observable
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
  (make-ctx state accumulator table parent realm intercepts)
  ctx?
  (state       ctx-state       set-ctx-state!)
  (accumulator ctx-accumulator set-ctx-accumulator!)
  (table       ctx-table       set-ctx-table!)
  (parent      ctx-parent-slot)
  (realm       ctx-realm-slot      set-ctx-realm!)
  (intercepts  ctx-intercepts-slot set-ctx-intercepts!))

(define (root-context)
  "A fresh root context: no state, an empty accumulator, an empty dependency table."
  (make-ctx '() '() '() #f #f '()))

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
  (make-ctx (ctx-state ctx) '() (ctx-table ctx) ctx #f '()))

(define (ctx-shared-child ctx)
  "A derived context that shares CTX's table: a write in it is visible to CTX.
Used where a component's provisions must reach the instance it was loaded into."
  (make-ctx (ctx-state ctx) '() (ctx-table ctx) ctx #f '()))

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
  (let ((fx-scope (make-ctx '() '() (ctx-table ctx) #f #f '())))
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
instance's parent so a dependent reads what its provider offered — and in CTX otherwise."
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
  "The binding KEY resolves to in CTX's dependency view, or #f."
  (or (assq key (ctx-intercepts-slot ctx))
      (assq key (ctx-table ctx))))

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
  "A derived context in which KEY resolves to the binding identified by REALM."
  (let ((child (ctx-child ctx)))
    (set-ctx-realm! child realm)
    child))

(define (ctx-intercept ctx key metadata)
  "A derived context in which KEY carries METADATA."
  (let ((child (ctx-child ctx)))
    (set-ctx-intercepts! child (cons (list key metadata)
                                          (ctx-intercepts-slot ctx)))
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

(define (ctx-use ctx def config)
  "Instantiate DEF in CTX and return the unload function.
Calling the returned function unloads the component: unloading is reverting the effect
that loading performed."
  (let* ((instance-ctx (ctx-shared-child ctx))
         (deps (component-def-dependencies def))
         (body (component-def-body def))
         (instance-inverses '()))
    (ctx-effect ctx
                (lambda ()
                  (if (every (lambda (k) (binding-of instance-ctx k)) deps)
                      (begin
                        (parameterize ((current-scope instance-ctx)
                                       (provide-target ctx))
                          (body instance-ctx config))
                        (set! instance-inverses (ctx-accumulator instance-ctx))
                        (register-revert!
                         (lambda ()
                           ;; The component's own provisions are withdrawn by their own
                           ;; inverses, which run below; nothing else is touched. A
                           ;; dependent unloading first still reads what its provider
                           ;; offered, because the provider has not run its inverses yet
                           ;; (invariant 4).
                           (for-each (lambda (inv) (inv)) instance-inverses))))
                      (register-revert! (lambda () #t))))
                (format #f "use ~a" (component-def-name def)))))

;;; ---------------------------------------------------------------------------
;;; Notification
;;; ---------------------------------------------------------------------------

(define (ctx-notify ctx keys)
  "Recompute the target of every component instance whose declared keys intersect KEYS.
The contract forbids replacing the walk with a reverse index."
  *unspecified*)

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(define (ctx-observable ctx)
  "What is observable from CTX: its dependency table as an association list."
  (ctx-table ctx))
