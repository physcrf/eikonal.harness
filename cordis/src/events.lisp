;;;; events.lisp --- event bus and dispatch modes
;;;;
;;;; Port of vendor/cordis/src/events.ts.
;;;;
;;;; Two JavaScript constructs are replaced:
;;;;
;;;; * the optional leading `thisArg` of a dispatch is gone, because a Common
;;;;   Lisp listener has no `this`.  Filtering uses the dispatching context
;;;;   directly, and the registering context is bound to *DISPATCH-CTX* for the
;;;;   built-in listener that needs it (`internal/listener`).
;;;; * `await` is gone: `parallel` runs every listener and aggregates the
;;;;   errors instead of settling promises.
;;;;
;;;; One vocabulary is tightened.  Event names are normalized to keywords where
;;;; the original only ever spells them as strings and compares those strings.
;;;; A caller may still pass a symbol or a string; either way the same listeners
;;;; hear the event.

(in-package #:cordis)

(defstruct (hook (:constructor make-hook (&key ctx callback global)))
  "Registered listener record.

Where the listener sits in the dispatch order is not recorded here.  PREPEND
decides where HOOK-LIST-ADD inserts the hook, and the node's position is what a
dispatch reads back."
  (ctx nil)
  (callback nil)
  (global nil))

(defstruct (hook-list (:constructor make-hook-list))
  "The listeners of one event, in dispatch order, as a linked chain.

A node is a (HOOK . NEXT) cons.  Keeping the last node makes appending a plain
listener O(1), which is what the original gets from pushing onto its array; the
port copied the list on every registration only because it replaced the hash
table's value rather than extending it.  A prepended listener is inserted at the
head instead, so it runs before the appended ones."
  (head nil)
  (tail nil))

(defvar *dispatch-ctx* nil
  "The context an event is being dispatched from.

The TypeScript original passes it as the dispatch `this`; the built-in
`internal/listener` listener reads `this.fiber` from it.")

(defun updating-fiber ()
  "The fiber whose config or update is being dispatched, or NIL.

Stands in for the `this` the original hands a listener: it passes the fiber as the
waterfall's receiver, and a listener reads `this.entry`, `this.runtime`, and
`this.ctx` from it.  NIL means the dispatch is not a fiber transition, which is
how a listener tells the two apart."
  (or *updating-fiber*
      (and *dispatch-ctx* (context-fiber *dispatch-ctx*))))

(defclass events-service ()
  ((ctx :initarg :ctx :accessor events-ctx)
   ;; Synchronized because a dispatch can now run on a thread other than the one
   ;; registering: the agent loop hands parallel-safe tool bodies to workers, and
   ;; a body that emits an event reads this table while the caller may be adding a
   ;; listener to it.  HOOKS-LOCK serializes creation, and also every append and
   ;; removal: a reader that races one sees the new listener or does not, which is
   ;; legal, but two *writers* that raced each other would both link onto the same
   ;; tail node and lose one of the two listeners.
   (hooks :initform (make-hash-table :test 'eq :synchronized t) :accessor events-hooks)
   (hooks-lock :initform (eikonal.harness.threads:make-mutex :name "cordis event hooks")
               :reader events-hooks-lock))
  (:documentation
   "Event bus installed as `ctx.events`.

Supports concurrent, synchronous, serial, bail, and waterfall dispatch and
disposes listeners with their owning fiber."))

(defmethod print-object ((service events-service) stream)
  "Print SERVICE as the number of event names carrying listeners."
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d event~:p" (hash-table-count (events-hooks service)))))

;;; ---------------------------------------------------------------------------
;;; Hook storage
;;; ---------------------------------------------------------------------------

(defun event-key (name)
  "Canonical hash key for the event NAME: a keyword.

A keyword key is what lets a symbol from the caller's package, a keyword, and
the equivalent string reach the same listeners.  The original gets that by
spelling every event name as a string; normalizing here means a symbol's own
package cannot split one event into several."
  (etypecase name
    (keyword name)
    (symbol (intern (symbol-name name) :keyword))
    (string (intern (string-upcase name) :keyword))))

(defun hook-list-add (list hook &key prepend)
  "Add HOOK to LIST.  PREPEND inserts it at the head, the default appends it.

A prepended listener therefore runs before every appended one and, among
prepends, the most recently registered first, which is the order the original's
`unshift` produces."
  (let ((node (cons hook nil)))
    (cond
      ((null (hook-list-head list))
       (setf (hook-list-head list) node
             (hook-list-tail list) node))
      (prepend
       (setf (cdr node) (hook-list-head list)
             (hook-list-head list) node))
      (t
       (setf (cdr (hook-list-tail list)) node
             (hook-list-tail list) node)))
    list))

(defun hook-list-hooks (list)
  "The hooks in LIST, in dispatch order, as a fresh list."
  (loop for node = (hook-list-head list) then (cdr node)
        while node
        collect (car node)))

(defun hook-list-reset (list hooks)
  "Replace LIST's hooks with HOOKS, a fresh list in dispatch order."
  (setf (hook-list-head list) nil
        (hook-list-tail list) nil)
  (dolist (hook hooks list)
    (hook-list-add list hook)))

(defun events-hook-list (events name)
  "The HOOK-LIST for NAME's key, created on demand.

The lookup and the creation are one critical section: two threads that both find
the key missing would each build a list, and the one that loses the SETF would
leave its listeners on an orphan no dispatch ever reads."
  (let ((key (event-key name)))
    (or (gethash key (events-hooks events))
        (eikonal.harness.threads:with-mutex ((events-hooks-lock events))
          (or (gethash key (events-hooks events))
              (setf (gethash key (events-hooks events)) (make-hook-list)))))))

(defun events-add-hook (events name hook &key prepend)
  "Add HOOK to NAME's listeners, first when PREPEND is set.

The append shares the creation lock: two writers that raced an unprotected append
would both link onto the same tail node, and whichever wrote second would drop the
other's listener from the chain."
  (let ((list (events-hook-list events name)))
    (eikonal.harness.threads:with-mutex ((events-hooks-lock events))
      (hook-list-add list hook :prepend prepend))))

(defun events-remove-hook (events name callback)
  "Remove the first hook for NAME whose callback is CALLBACK.

Answers T when a listener was removed.  The chain is rebuilt rather than
relinked, which costs one pass over the event's listeners and happens only when
a disposer runs.  The rebuild takes the same lock as an append, so a listener
added concurrently is never dropped by the replacement."
  (let ((list (events-hook-list events name)))
    (eikonal.harness.threads:with-mutex ((events-hooks-lock events))
      (let* ((hooks (hook-list-hooks list))
             ;; One hook, not every hook with this callback: a callback registered
             ;; twice owns two listeners, and the original's findIndex + splice
             ;; removes only the first, so each disposer takes back its own.
             (remaining (remove callback hooks :key #'hook-callback :test #'eq :count 1)))
        (when (/= (length remaining) (length hooks))
          (hook-list-reset list remaining)
          t)))))

(defun internal-event-p (name)
  "Return T when NAME is an internal framework event.

Internal events are the ones whose key carries the `internal/` prefix, which is
the same test the original makes on the name string; comparing symbol names
drops the hand-written case folding, since a key is a symbol by then."
  (let ((string (symbol-name (event-key name))))
    (and (>= (length string) 9)
         (string-equal string "INTERNAL/" :end1 9))))

;;; ---------------------------------------------------------------------------
;;; Dispatch
;;; ---------------------------------------------------------------------------

(defun events-dispatch (events mode name args ctx)
  "Resolve the listener callbacks for one dispatch.

MODE is reported on `internal/dispatch`.  CTX supplies the listener filter and
receives the diagnostic event."
  (unless (internal-event-p name)
    (context-emit ctx 'internal/dispatch mode name args ctx))
  (let ((filter (context-filter ctx))
        (callbacks '()))
    (loop for node = (hook-list-head (events-hook-list events name)) then (cdr node)
          while node
          do (let ((hook (car node)))
               (when (or (hook-global hook)
                         (null filter)
                         (funcall filter (hook-ctx hook)))
                 (push (hook-callback hook) callbacks))))
    (nreverse callbacks)))

(defun context-emit (ctx name &rest args)
  "Dispatch NAME synchronously, ignoring listener return values."
  (let ((*dispatch-ctx* ctx))
    (dolist (callback (events-dispatch (context-events ctx) :emit name args ctx))
      (apply callback args)))
  nil)

(defun context-parallel (ctx name &rest args)
  "Run every listener for NAME, then signal an AGGREGATE-ERROR if any failed.

Every listener runs even when an earlier one fails.

`internal/dispatch` observers see mode :PARALLEL here.  The original reports
`emit` for a parallel dispatch, because its PARALLEL method passes that literal
to `dispatch`; reporting the actual mode is deliberate, as the mode is
diagnostic metadata and :PARALLEL is what it claims to describe."
  (let ((errors '()))
    (let ((*dispatch-ctx* ctx))
      (dolist (callback (events-dispatch (context-events ctx) :parallel name args ctx))
        (handler-case (apply callback args)
          (error (condition) (push condition errors)))))
    (when errors
      (error 'aggregate-error :errors (nreverse errors))))
  nil)

(defun context-serial (ctx name &rest args)
  "Run listeners for NAME in order until one returns a non-NIL bail value."
  (let ((*dispatch-ctx* ctx))
    (dolist (callback (events-dispatch (context-events ctx) :serial name args ctx))
      (let ((result (apply callback args)))
        (when (bailed-p result)
          (return-from context-serial result))))))

(defun context-bail (ctx name &rest args)
  "Run listeners for NAME synchronously until one returns a non-NIL bail value."
  (let ((*dispatch-ctx* ctx))
    (dolist (callback (events-dispatch (context-events ctx) :bail name args ctx))
      (let ((result (apply callback args)))
        (when (bailed-p result)
          (return-from context-bail result))))))

(defun context-waterfall (ctx name &rest args)
  "Compose listeners for NAME around the final `next` callback.

The last element of ARGS is the innermost continuation.  Listeners run
outermost first and receive it as their final argument; a listener that returns
without calling it vetoes the rest of the chain, including the innermost
behaviour.  Values propagate through `next`'s return value.

The innermost continuation is called with the listener arguments followed by
the continuation itself, matching the original where JavaScript simply ignores
the extra arguments.  Its lambda list must therefore accept them."
  (let ((callbacks (events-dispatch (context-events ctx) :waterfall name args ctx))
        (inner (car (last args)))
        (rest (butlast args)))
    (labels ((next ()
               (let ((callback (or (pop callbacks) inner)))
                 (apply callback (append rest (list #'next))))))
      (let ((*dispatch-ctx* ctx))
        (next)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun events-register (events ctx label name callback &key prepend global)
  "Store CALLBACK as an effect on CTX's fiber.

Returns the effect disposer, which unregisters the listener."
  (fiber-effect (context-fiber ctx)
    (lambda ()
      (events-add-hook events name
                       (make-hook :ctx ctx
                                  :callback callback
                                  :global global)
                       :prepend prepend)
      (lambda () (events-remove-hook events name callback)))
    label))

(defun context-on (ctx name callback &key prepend global)
  "Register an event listener owned by CTX's fiber.

The listener is removed automatically when the fiber unloads.  Returns a
disposer that removes it, or the replacement produced by an
`internal/listener` interceptor."
  (fiber-assert-active (context-fiber ctx))
  ;; The listener registered here is replaced through `internal/listener`, whose
  ;; payload is the original's options object; it stays a single plist argument.
  (let ((result (context-bail ctx 'internal/listener name callback
                              (list :prepend prepend :global global))))
    (if (bailed-p result)
        result
        (events-register (context-events ctx) ctx
                         (format nil "ctx.on(~s)" name)
                         name callback
                         :prepend prepend :global global))))

(defun context-once (ctx name callback &key prepend global)
  "Register a listener that disposes itself after its first call."
  (let ((dispose nil))
    (setf dispose
          (context-on ctx name
                      (lambda (&rest args)
                        (funcall dispose)
                        (apply callback args))
                      :prepend prepend :global global))
    dispose))

;;; ---------------------------------------------------------------------------
;;; Built-in framework listeners
;;; ---------------------------------------------------------------------------

(defun make-events-service (ctx)
  "Create the event bus for CTX and install the two framework listeners."
  (let ((events (make-instance 'events-service :ctx ctx)))
    ;; Install the service on the context first: the listeners below are
    ;; registered through CONTEXT-ON, which dispatches on CTX.
    (setf (context-events ctx) events)

    ;; `internal/listener`: an `internal/update` listener belongs to the
    ;; registering fiber's own hook list, not to the shared event table, so it
    ;; runs when that fiber's config updates.  Returning a disposer from this
    ;; bail listener replaces the ordinary registration.
    (context-on ctx 'internal/listener
                (lambda (name callback options)
                  (let ((key (event-key name)))
                    (when (and (eq key :internal/update)
                               (not (getf options :global)))
                      (let ((fiber (context-fiber *dispatch-ctx*)))
                        (setf (gethash key (fiber-hooks fiber))
                              (if (getf options :prepend)
                                  (cons callback (gethash key (fiber-hooks fiber)))
                                  (append (gethash key (fiber-hooks fiber))
                                          (list callback))))
                        (lambda ()
                          (setf (gethash key (fiber-hooks fiber))
                                (remove callback (gethash key (fiber-hooks fiber))
                                        :test #'eq))
                          t)))))
                :global t)

    ;; `internal/update`: chain the updating fiber's own listeners around the
    ;; built-in behaviour.  Registered prepended and global so it always runs
    ;; first and is never filtered out.
    (context-on ctx 'internal/update
                (lambda (config no-save next)
                  (let* ((fiber (updating-fiber))
                         (callbacks (copy-list
                                     (and fiber
                                          (gethash :internal/update
                                                   (fiber-hooks fiber))))))
                    ;; The registered listeners take (CONFIG NO-SAVE NEXT); the
                    ;; built-in continuation takes no arguments, matching the
                    ;; original where JavaScript discards the extra ones.
                    (labels ((chain ()
                               (let ((callback (pop callbacks)))
                                 (if callback
                                     (funcall callback config no-save #'chain)
                                     (funcall next)))))
                      (chain))))
                :global t :prepend t)

    events))
