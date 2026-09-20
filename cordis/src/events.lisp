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

(in-package #:cordis)

(defstruct (hook (:constructor make-hook (&key ctx callback prepend global)))
  "Registered listener record."
  (ctx nil)
  (callback nil)
  (prepend nil)
  (global nil))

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
   (hooks :initform (make-hash-table :test 'equal) :accessor events-hooks))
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
  "Canonical hash key for the event NAME.

Keys are strings, the way the original spells every event name.  A symbol from
the caller's package then reaches the same listeners as the framework's own
symbol, which matters for the `internal/*` events a plugin listens to."
  (string name))

(defun events-hook-list (events name)
  "The hook list for NAME, created on demand."
  (let ((key (event-key name)))
    (or (gethash key (events-hooks events))
        (setf (gethash key (events-hooks events)) '()))))

(defun events-add-hook (events name hook)
  "Add HOOK to NAME's listener list, first when HOOK-PREPEND is set."
  (let ((key (event-key name)))
    (setf (gethash key (events-hooks events))
          (if (hook-prepend hook)
              (cons hook (events-hook-list events name))
              (append (events-hook-list events name) (list hook))))))

(defun events-remove-hook (events name callback)
  "Remove the first hook for NAME whose callback is CALLBACK."
  (let ((hooks (events-hook-list events name)))
    (let ((remaining (remove callback hooks :key #'hook-callback :test #'eq)))
      (setf (gethash (event-key name) (events-hooks events)) remaining)
      (and (/= (length remaining) (length hooks)) t))))

(defun internal-event-p (name)
  "Return T when NAME is an internal framework event."
  (let ((string (string name)))
    (and (>= (length string) 9)
         (string-equal (subseq string 0 9) "internal/"))))

;;; ---------------------------------------------------------------------------
;;; Dispatch
;;; ---------------------------------------------------------------------------

(defun events-dispatch (events mode name args ctx)
  "Resolve the listener callbacks for one dispatch.

MODE is reported on `internal/dispatch`.  CTX supplies the listener filter and
receives the diagnostic event."
  (unless (internal-event-p name)
    (context-emit ctx 'internal/dispatch mode name args ctx))
  (let ((filter (context-filter ctx)))
    (mapcar #'hook-callback
            (serapeum:filter (lambda (hook)
                               (or (hook-global hook)
                                   (null filter)
                                   (funcall filter (hook-ctx hook))))
                             (events-hook-list events name)))))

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
                                  :prepend prepend
                                  :global global))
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
                  (when (and (equal (string name) "internal/update")
                             (not (getf options :global)))
                    (let ((fiber (context-fiber *dispatch-ctx*)))
                      (setf (gethash 'internal/update (fiber-hooks fiber))
                            (if (getf options :prepend)
                                (cons callback
                                      (gethash 'internal/update (fiber-hooks fiber)))
                                (append (gethash 'internal/update (fiber-hooks fiber))
                                        (list callback))))
                      (lambda ()
                        (setf (gethash 'internal/update (fiber-hooks fiber))
                              (remove callback
                                      (gethash 'internal/update (fiber-hooks fiber))
                                      :test #'eq))
                        t))))
                :global t)

    ;; `internal/update`: chain the updating fiber's own listeners around the
    ;; built-in behaviour.  Registered prepended and global so it always runs
    ;; first and is never filtered out.
    (context-on ctx 'internal/update
                (lambda (config no-save next)
                  (let* ((fiber (updating-fiber))
                         (callbacks (copy-list
                                     (and fiber
                                          (gethash 'internal/update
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