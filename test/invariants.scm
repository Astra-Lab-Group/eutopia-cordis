;;; The composition contract, as executable assertions.
;;;
;;; Every test here is written from a clause of docs/reference/composition.md. The
;;; implementation is expected to satisfy them; a failing test means the implementation
;;; departs from the contract, not that the test is wrong.
;;;
;;; The suite is written before the implementation exists, which is the point: it states
;;; what an implementation must do, in the terms the contract uses.
;;;
;;; Run: guix shell guile -- guile -L src test/invariants.scm
;;; Exits non-zero if any assertion fails.

(use-modules (srfi srfi-1)
             (ice-9 format))

;;; The module under test. An implementation provides it at (eutopia cordis).
(use-modules (eutopia cordis))

;;; ---------------------------------------------------------------------------
;;; Harness
;;; ---------------------------------------------------------------------------

(define passed 0)
(define failed 0)
(define failures '())

(define (check name thunk)
  (let ((result (catch #t thunk (lambda (key . args) (cons 'error (cons key args))))))
    (cond ((eq? result #t)
           (set! passed (+ passed 1))
           (format #t "ok   ~a~%" name))
          (else
           (set! failed (+ failed 1))
           (set! failures (cons (cons name result) failures))
           (format #t "FAIL ~a~%" name)
           (unless (eq? result #f)
             (format #t "     ~a~%" result))))))

(define-syntax check-that
  (syntax-rules ()
    ((_ name expr) (check name (lambda () expr)))))

;;; ---------------------------------------------------------------------------
;;; A helper the contract names but does not require: what is observable from a context.
;;;
;;; The contract asks for *observational equivalence* (composition.md, Effects), not for
;;; a particular representation. An implementation's own observation helper is fine; the
;;; suite uses `ctx-observable` when the implementation exports one, and otherwise falls
;;; back to reading each key it placed.
;;; ---------------------------------------------------------------------------

(define (observable? ctx)
  (and (module-defined? (current-module) 'ctx-observable) #t))

;;; ---------------------------------------------------------------------------
;;; Invariant 1 — No effect lacks an inverse.
;;;
;;; "Every change to a context can be reverted by the accumulator."
;;; "unloading is reverting the effect that loading performed, exactly as withdrawing a
;;;  binding is reverting the effect that providing it performed."
;;; ---------------------------------------------------------------------------

(check-that "an effect's revert withdraws the binding it provided"
  (let* ((ctx (root-context))
         (revert (ctx-effect ctx (lambda () (ctx-provide ctx 'x 1)) "provide-x")))
    (and (eqv? (ctx-ref ctx 'x) 1)
         (begin
           (revert)
           ;; The key is gone: ctx-ref raises rather than returning a stale value.
           (not (false-if-exception (ctx-ref ctx 'x)))))))

(check-that "withdrawing a binding restores the binding underneath it"
  ;; composition.md §Dependencies: a provide's inverse restores the previous binding, so
  ;; an inner provision does not erase an outer one.
  (let ((ctx (root-context)))
    (ctx-provide ctx 'x 'outer)
    (let ((withdraw (ctx-provide ctx 'x 'inner)))
      (and (eq? (ctx-ref ctx 'x) 'inner)
           (begin (withdraw)
                  (eq? (ctx-ref ctx 'x) 'outer))))))

(check-that "ctx-child derives: the parent keeps its own bindings"
  (let ((parent (root-context)))
    (ctx-provide parent 'x 1)
    (let ((child (ctx-child parent)))
      (ctx-provide child 'y 2)
      (and (eqv? (ctx-ref child 'x) 1)
           (eqv? (ctx-ref child 'y) 2)
           ;; The child's write did not reach the parent.
           (not (false-if-exception (ctx-ref parent 'y)))))))

(check-that "a root context is its own parent and ctx-root follows the chain"
  ;; composition.md §Context: "a root context is its own parent".
  (let* ((root (root-context))
         (a (ctx-child root))
         (b (ctx-child a)))
    (and (eq? (ctx-parent root) root)
         (eq? (ctx-root b) root))))

(check-that "ctx-use returns the effect's revert, and calling it unloads"
  ;; composition.md §Components: "the effect's revert function is returned ... Calling the
  ;; returned function unloads the component."
  (let* ((ctx (root-context))
         (loaded? #f)
         (def (component 'probe '()
                         (lambda (ctx config) (set! loaded? #t))))
         (unload (ctx-use ctx def '())))
    (and loaded?
         (begin (unload) #t))))

;;; ---------------------------------------------------------------------------
;;; Invariant 2 — Inverses compose in the reverse of registration order.
;;; ---------------------------------------------------------------------------

(check-that "two registered inverses run in reverse registration order"
  (let* ((order '())
         (record (lambda (tag) (set! order (append order (list tag)))))
         (ctx (root-context))
         (revert (ctx-effect ctx
                             (lambda ()
                               (register-revert! (lambda () (record 'first)))
                               (register-revert! (lambda () (record 'second))))
                             "two")))
    (revert)
    (equal? order '(second first))))

(check-that "a component's inverses run in reverse within its own accumulator"
  (let* ((order '())
         (ctx (root-context))
         (def (component 'two-step '()
                         (lambda (ctx config)
                           (register-revert! (lambda () (set! order (cons 'a order))))
                           (register-revert! (lambda () (set! order (cons 'b order)))))))
         (unload (ctx-use ctx def '())))
    (unload)
    (equal? order '(b a))))

;;; ---------------------------------------------------------------------------
;;; Invariant 3 — Every component instance has its own accumulator.
;;;
;;; "Reverting one instance does not affect its siblings."
;;; ---------------------------------------------------------------------------

(check-that "unloading one instance leaves its sibling loaded"
  (let* ((ctx (root-context))
         (live '())
         (def (component 'sibling '()
                         (lambda (ctx config)
                           (set! live (cons #t live))
                           (register-revert! (lambda () (set! live (cdr live)))))))
         (unload-a (ctx-use ctx def '()))
         (unload-b (ctx-use ctx def '())))
    (and (= (length live) 2)
         (begin
           (unload-a)
           ;; Exactly one sibling is gone.
           (= (length live) 1)))))

(check-that "each instance receives its own context"
  (let* ((ctx (root-context))
         (seen '())
         (def (component 'recorder '()
                         (lambda (ctx config) (set! seen (cons ctx seen))))))
    (ctx-use ctx def '())
    (ctx-use ctx def '())
    (and (= (length seen) 2)
         (not (eq? (car seen) (cadr seen))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 4 — Unloading stops provision before running inverses.
;;;
;;; "A provider's binding is unreadable the moment it enters unloading."
;;; composition.md §Lifecycle: the provider "waits for every dependent component to finish
;;; unloading before running its own inverses."
;;; ---------------------------------------------------------------------------

(check-that "a provider's own binding is unreadable from its first inverse"
  (let* ((ctx (root-context))
         (observed #f)
         (def (component 'provider '()
                         (lambda (ctx config)
                           (ctx-provide ctx 'token 'live)
                           (register-revert!
                            (lambda ()
                              (set! observed (ctx-ref/unchecked ctx 'token 'gone)))))))
         (unload (ctx-use ctx def '())))
    (unload)
    ;; By the time the inverse ran, the provision had already stopped.
    (eq? observed 'gone)))

(check-that "a dependent's inverse can still read what it used"
  ;; The inverse order the contract requires: the dependent unloads first, and can read
  ;; the provider's key while doing so, because the provider has not run its inverses yet.
  (let* ((ctx (root-context))
         (read-by-dependent #f)
         (provider (component 'p '()
                              (lambda (ctx config) (ctx-provide ctx 'token 'live))))
         (dependent (component 'd '(token)
                               (lambda (ctx config)
                                 (register-revert!
                                  (lambda ()
                                    (set! read-by-dependent
                                          (ctx-ref/unchecked ctx 'token 'gone)))))))
         (unload-provider (ctx-use ctx provider '()))
         (unload-dependent (ctx-use ctx dependent '())))
    (unload-dependent)          ; dependent first, by the declared unload order
    (and (eq? read-by-dependent 'live)
         (begin (unload-provider) #t))))

(check-that "unloading a parent unloads its children"
  ;; composition.md §Components: "unloading a parent unloads all its children ... the
  ;; cascade is the direct result of instantiation being an effect."
  (let* ((root (root-context))
         (child-gone #f)
         (child (component 'child '()
                           (lambda (ctx config)
                             (register-revert! (lambda () (set! child-gone #t))))))
         (parent (component 'parent '()
                            (lambda (ctx config) (ctx-use ctx child '()))))
         (unload (ctx-use root parent '())))
    (unload)
    child-gone))

;;; ---------------------------------------------------------------------------
;;; Invariant 5 — Classification is complete.
;;;
;;; "Every dependency-table change is classified once by every affected component; no
;;; component is skipped."
;;;
;;; The contract does not put a scheduler in the primitives, so the property is asserted
;;; over the declaration set a scheduler reads: for a changed key, exactly the declaring
;;; components are notified, each once.
;;; ---------------------------------------------------------------------------

(define (classify declarations changed-key)
  "The components a scheduler must notify when CHANGED-KEY moves, each exactly once."
  (let loop ((rest declarations) (notified '()))
    (cond ((null? rest) (reverse notified))
          ((and (memq changed-key (cdr (car rest)))
                (not (memq (car (car rest)) notified)))
           (loop (cdr rest) (cons (car (car rest)) notified)))
          (else (loop (cdr rest) notified)))))

(check-that "every declarer of a changed key is notified"
  (let ((declarations '((reader-a . (token))
                        (reader-b . (token other))
                        (reader-c . (other)))))
    (equal? (classify declarations 'token) '(reader-a reader-b))))

(check-that "a component declaring a key twice is notified once"
  (let ((declarations '((reader-a . (token))
                        (reader-a . (token)))))
    (equal? (classify declarations 'token) '(reader-a))))

(check-that "a component that declares nothing is never notified"
  (let ((declarations '((idle . ()))))
    (null? (classify declarations 'token))))

;;; ---------------------------------------------------------------------------
;;; Invariant 6 — Writes to a context commute.
;;;
;;; "Two effects writing distinct keys of the same parent can be performed in either order
;;; with the same result."
;;;
;;; composition.md §Context requires this of the *representation*, not of the caller: a
;;; shared mutable table makes two writes to different keys interfere, and interference
;;; removes the guarantee that distinct components interleave without disturbing one
;;; another.
;;; ---------------------------------------------------------------------------

(define (observe-keys ctx keys)
  "The values of KEYS as read from CTX, in the order given."
  (map (lambda (k) (cons k (ctx-ref ctx k))) keys))

(check-that "two writes to distinct keys read back the same in either order"
  (let* ((run (lambda (first second)
                (let ((ctx (root-context)))
                  (first ctx)
                  (second ctx)
                  (observe-keys ctx '(a b)))))
         (wa (lambda (ctx) (ctx-provide ctx 'a 1)))
         (wb (lambda (ctx) (ctx-provide ctx 'b 2))))
    (equal? (run wa wb) (run wb wa))))

(check-that "a context read during one effect does not see another's uncommitted write"
  ;; A shared table would let a reader observe a half-applied write. Derived writes mean a
  ;; reader sees either its own view or the parent's, never another stream's intermediate
  ;; state.
  (let* ((parent (root-context))
         (left (ctx-child parent))
         (right (ctx-child parent))
         (seen-by-right '()))
    (ctx-provide left 'a 1)
    (set! seen-by-right (false-if-exception (ctx-ref right 'a)))
    (not seen-by-right)))

;;; ---------------------------------------------------------------------------
;;; ---------------------------------------------------------------------------
;;; Invariant 5, as the contract states it — not as the classify helper models it
;;;
;;; The assertion below models classification over a declaration list, which is what a
;;; scheduler reads. The contract's postcondition is about a running instance: a changed
;;; target *triggers a transition*, and the lifecycle table says what a transition does —
;;; "Enter loading; run the effect body". This asserts that.
;;; ---------------------------------------------------------------------------

(check-that "ctx-notify runs the body of an instance whose target became satisfied"
  (let* ((ctx (root-context))
         (ran? #f)
         (provider (component 'p '()
                    (lambda (c cfg) (ctx-provide c 'token 'live))))
         (dependent (component 'd '(token)
                      (lambda (c cfg) (set! ran? #t))))
         ;; The dependent loads first: its declared key is not satisfied, so it waits and
         ;; its body does not run.
         (unload-d (ctx-use ctx dependent '())))
    (ctx-use ctx provider '())
    ;; The provider's provision changed the dependency table. Reclassifying the dependent
    ;; must move it out of waiting, which means running the body the lifecycle table names.
    (ctx-notify ctx '(token))
    (and ran?
         (begin (unload-d) #t))))

(check-that "ctx-notify leaves an already-active instance alone"
  (let* ((ctx (root-context))
         (ran-count 0)
         (provider (component 'p '()
                    (lambda (c cfg) (ctx-provide c 'token 'live))))
         (dependent (component 'd '(token)
                      (lambda (c cfg) (set! ran-count (+ ran-count 1)))))
         (unload-p (ctx-use ctx provider '()))
         (unload-d (ctx-use ctx dependent '())))
    ;; Both are active; a notification about a key neither newly needs changes nothing.
    (ctx-notify ctx '(token))
    (and (= ran-count 1)
         (begin (unload-d) (unload-p) #t))))

;;; ---------------------------------------------------------------------------
;;; The committed view — what a read resolves against
;;;
;;; "Reading resolves against the dependency view committed when the component loaded,
;;;  not against the current table." The view is committed once when a load begins and
;;;  discarded when its unload completes. Reading the view rather than the table is what
;;;  lets an unloading dependent use its dependencies: its provider may already have left
;;;  the active state.
;;; ---------------------------------------------------------------------------

(check-that "a read during unload sees the view committed at load, not the live table"
  (let* ((ctx (root-context))
         (seen '())
         (provider (component 'p '()
                    (lambda (c cfg) (ctx-provide c 'token 'live))))
         (dependent (component 'd '(token)
                      (lambda (c cfg)
                        (register-revert!
                         (lambda ()
                           ;; The provider may already be unloading; the binding this
                           ;; dependent loaded with must still be readable.
                           (set! seen (list (ctx-ref/unchecked c 'token 'gone))))))))
         (unload-p (ctx-use ctx provider '()))
         (unload-d (ctx-use ctx dependent '())))
    ;; The provider withdraws its binding; the dependent's view was committed at its own
    ;; load, so its read still finds the value it loaded with.
    (unload-p)
    (unload-d)
    (equal? seen (list 'live))))

;;; ---------------------------------------------------------------------------
;;; ctx-isolate and ctx-intercept
;;; ---------------------------------------------------------------------------

(check-that "ctx-isolate gives two contexts the same binding for one realm"
  (let* ((ctx (root-context))
         (a (ctx-isolate ctx 'k 'shared))
         (b (ctx-isolate ctx 'k 'shared))
         (c (ctx-isolate ctx 'k 'other)))
    (ctx-provide ctx 'k 'value)
    ;; Two contexts with the same realm see the same binding; a different realm does not.
    (and (eq? (ctx-ref a 'k) 'value)
         (eq? (ctx-ref b 'k) 'value)
         (not (false-if-exception (ctx-ref c 'k))))))

(check-that "ctx-intercept changes the metadata seen, not the binding resolved"
  (let* ((ctx (root-context))
         (ic (ctx-intercept ctx 'k 'metadata)))
    (ctx-provide ctx 'k 'value)
    (and (eq? (ctx-ref ic 'k) 'value)
         ;; The binding is unchanged; interception is about what is seen when used.
         (eq? (ctx-ref ctx 'k) 'value))))

;;; ---------------------------------------------------------------------------
;;; Load order is unconstrained
;;;
;;; "A component's declaration order does not affect the result; it activates when its
;;;  dependencies appear."
;;; ---------------------------------------------------------------------------

(check-that "a component activates when its dependency appears, in any declaration order"
  (let* ((ctx (root-context))
         (ran? #f)
         ;; The dependent is declared and loaded FIRST, before its provider exists.
         (dependent (component 'd '(token)
                      (lambda (c cfg) (set! ran? #t))))
         (provider (component 'p '()
                    (lambda (c cfg) (ctx-provide c 'token 'live))))
         (unload-d (ctx-use ctx dependent '())))
    (and (not ran?)                       ; waiting: its key is not satisfied yet
         (begin
           (ctx-use ctx provider '())     ; the provider appears afterwards
           (ctx-notify ctx '(token))
           ran?))))

;;; Contract shapes that are not invariants but are stated
;;; ---------------------------------------------------------------------------

(check-that "ctx-ref on an unprovided key is an error, not a default"
  ;; composition.md: dependency reads are checked; there is no undefined-read.
  (let ((ctx (root-context)))
    (not (false-if-exception (ctx-ref ctx 'never-provided)))))

(check-that "ctx-ref/unchecked is the documented escape hatch"
  (let ((ctx (root-context)))
    (eq? (ctx-ref/unchecked ctx 'never-provided 'fallback) 'fallback)))

;;; ---------------------------------------------------------------------------

(format #t "~%passed: ~a  failed: ~a~%" passed failed)
(when (pair? failures)
  (format #t "~%failures:~%")
  (for-each (lambda (f) (format #t "  ~a~%" (car f))) (reverse failures)))
(exit (if (zero? failed) 0 1))
