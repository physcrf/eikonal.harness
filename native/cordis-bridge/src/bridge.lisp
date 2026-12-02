;;;; bridge.lisp --- the host compatibility seam for services not yet ported
;;;;
;;;; Both drivers mount their trees into EIKONAL.HARNESS.NATIVE.HOST, so a
;;;; hosted rule hands its service a HOST-CONTEXT.  Several native services still
;;;; import the Cordis context operations they were written against —
;;;; SESSION-PROJECTION, LLM-RETRY, AGENT, AGENT-LOOP, TOOLS, LLM, LLM-DEEPSEEK,
;;;; TOOL-BASH-PERSISTENT, and their helpers.  Those calls are compiled against
;;;; CORDIS:CONTEXT-EFFECT and friends, and no host context satisfies them.
;;;;
;;;; This file diverts the Cordis entry points the services call: when the
;;;; argument is a host value the call runs on the host; every other argument
;;;; reaches the original function unchanged, so a Cordis tree is unaffected.
;;;; It is deliberately one walled file, not a change to the vendored framework,
;;;; and it goes away with the last of those imports (each is a package change
;;;; from CORDIS to EIKONAL.HARNESS.NATIVE.HOST, which is the migration's normal
;;;; step).
;;;;
;;;; The entry points come in two shapes, and they are diverted differently:
;;;;
;;;;   * A plain function (CONTEXT-EFFECT, CONTEXT-GET, EVENTS-DISPATCH, the
;;;;     logger operations, …) is replaced by a wrapper that keeps the original.
;;;;     A Cordis reload overwrites that wrapper, so BOOT-TREE reinstalls it
;;;;     before mounting; the wrapper table makes a second install a no-op.
;;;;   * A slot accessor or another generic function (CONTEXT-FIBER, FIBER-CTX,
;;;;     FIBER-PARENT, …) must stay a generic function.  Replacing it with a
;;;;     plain lambda makes a later DEFCLASS reload unable to
;;;;     ENSURE-GENERIC-FUNCTION the accessor — the failure a second umbrella
;;;;     build surfaced.  It is extended with a primary method on T instead: a
;;;;     Cordis value selects its own more specific accessor primary, a host
;;;;     value takes the T method, and the generic function is never replaced.
;;;;
;;;; A host lookup signals HOST:UNKNOWN-SERVICE where Cordis signals
;;;; CORDIS:CANNOT-GET-ERROR.  The translation is here because consumers catch
;;;; the Cordis condition around an optional read (LAUNCH-ENVIRONMENT-OF and the
;;;; session store are the two the minimal boot reaches), and the distinction is
;;;; part of what they were written against, not of what the value means.

(in-package #:eikonal.harness.native.cordis-bridge)

(defvar *bridge-wrappers* (make-hash-table :test 'eq)
  "The wrapper this bridge installed for each replaced Cordis function.")

(defun %host-context-p (value)
  (eikonal.harness.native.host:host-context-p value))

(defun %host-fiber-p (value)
  (eikonal.harness.native.host:host-fiber-p value))

(defun %host-bus-p (value)
  (eikonal.harness.native.host:event-bus-p value))

(defun %host-logger-p (value)
  (eikonal.harness.native.host:logger-p value))

(defun %dismissed-host-service (name)
  "Translate a host's absent-service condition into the Cordis read condition."
  (error 'cordis:cannot-get-error :name name))

(defun %host-context-get (ctx name &rest arguments)
  (handler-case
      (apply #'eikonal.harness.native.host:context-get ctx name arguments)
    (eikonal.harness.native.host:unknown-service ()
      (%dismissed-host-service name))))

(defun %host-context-extend (ctx &rest overrides)
  "A host child of CTX from the Cordis EXTEND overrides the host knows."
  (let ((args '()))
    (loop for (key value) on overrides by #'cddr
          do (case key
               (:filter (setf (getf args :filter) value))
               (:name (setf (getf args :name) value))
               (:share (setf (getf args :share) value))
               (otherwise
                (error "the Cordis bridge does not map context-extend override ~s"
                       key))))
    (apply #'eikonal.harness.native.host:context-extend ctx args)))

(defun %host-context-plugin (ctx plugin &optional config)
  "Load a function PLUGIN in a host child scope of CTX and answer its fiber.

Only the function form is diverted.  A registered Cordis plugin or a class name
belongs to a Cordis tree, which the wrapper leaves to the original.  The callback
runs inside the child scope's effect, so disposing the answered fiber withdraws
everything it registered."
  (unless (functionp plugin)
    (error "the Cordis bridge diverts context-plugin only for a function, not ~s"
           plugin))
  (let ((scope (eikonal.harness.native.host:context-extend ctx :name "plugin")))
    (handler-case
        (progn
          (eikonal.harness.native.host:context-effect
           scope
           (lambda ()
             (let ((result (funcall plugin scope config)))
               ;; A Cordis plugin function may answer a disposer; anything else
               ;; (the settings installation answers a scope) is not one.
               (when (or (functionp result)
                         (and (listp result) (every #'functionp result)))
                 result)))
           "ctx.plugin")
          (eikonal.harness.native.host:context-fiber scope))
      (error (condition)
        (ignore-errors (eikonal.harness.native.host:dispose-context scope))
        (error condition)))))

(defun %host-context-inject (ctx dependencies callback)
  "Run CALLBACK in a host child scope, discarding its return value.

Cordis' CONTEXT-INJECT ignores what the callback answers; the settings
installation returns a scope object there, and the host's injection channel would
mistake it for a disposer.  The host scope itself is the returned fiber, whose
disposal withdraws everything the callback registered."
  (eikonal.harness.native.host:context-inject
   ctx dependencies
   (lambda (child config)
     (declare (ignore config))
     (funcall callback child config)
     nil)))

(defun %host-fiber-parent-context (fiber)
  "The context Cordis' FIBER-PARENT answers for a host FIBER.

Cordis' accessor reads the parent context; the host fiber records its parent
fiber.  The bridge translates, because the two consumers (the agent registry's
ancestor walk and the preset mount's subtree check) read the answer as a
context."
  (let ((parent (eikonal.harness.native.host:fiber-parent fiber)))
    (and parent (eikonal.harness.native.host:fiber-ctx parent))))

(defun %install-wrapper (name factory)
  "Replace NAME's function with FACTORY applied to the current function.

The current function is stored with the wrapper so a second install is a no-op;
after a Cordis reload replaced the wrapper, the new definition is wrapped in
turn.  Answers the installed wrapper."
  (let ((current (symbol-function name))
        (known (gethash name *bridge-wrappers*)))
    (unless (and known (eq current known))
      (let ((wrapper (funcall factory current)))
        (setf (gethash name *bridge-wrappers*) wrapper)
        (setf (symbol-function name) wrapper)))
    (gethash name *bridge-wrappers*)))

;;; ---------------------------------------------------------------------------
;;; Generic entry points: a T primary, never a replacement
;;; ---------------------------------------------------------------------------
;;;
;;; These stay generic functions.  Replacing a slot accessor with a plain lambda
;;; breaks the next DEFCLASS reload, and an :AROUND method is not enough: CLOS
;;; does not run around methods when no primary method is applicable, and a host
;;; value has no Cordis primary.  A primary method on T gives every value a
;;; primary; a Cordis context or fiber selects its own more specific accessor
;;; primary instead, and a host value takes the T method's host branch.

(defun %not-a-context-value (operation value expectation)
  (error 'simple-error
         :format-control "~a: ~s is not a ~a"
         :format-arguments (list operation value expectation)))

(defmethod cordis:context-fiber ((ctx t))
  (if (%host-context-p ctx)
      (eikonal.harness.native.host:context-fiber ctx)
      (%not-a-context-value 'cordis:context-fiber ctx "Cordis context")))

(defmethod cordis:context-root ((ctx t))
  (if (%host-context-p ctx)
      (eikonal.harness.native.host:context-root ctx)
      (%not-a-context-value 'cordis:context-root ctx "Cordis context")))

(defmethod cordis:context-events ((ctx t))
  (if (%host-context-p ctx)
      (eikonal.harness.native.host:context-events ctx)
      (%not-a-context-value 'cordis:context-events ctx "Cordis context")))

(defmethod cordis:context-reflect ((ctx t))
  (if (%host-context-p ctx)
      :host-context-reflect
      (%not-a-context-value 'cordis:context-reflect ctx "Cordis context")))

(defmethod cordis:fiber-ctx ((fiber t))
  (if (%host-fiber-p fiber)
      (eikonal.harness.native.host:fiber-ctx fiber)
      (%not-a-context-value 'cordis:fiber-ctx fiber "Cordis fiber")))

(defmethod cordis:fiber-parent ((fiber t))
  (if (%host-fiber-p fiber)
      (%host-fiber-parent-context fiber)
      (%not-a-context-value 'cordis:fiber-parent fiber "Cordis fiber")))

(defmethod cordis:fiber-state ((fiber t))
  (if (%host-fiber-p fiber)
      (eikonal.harness.native.host:fiber-state fiber)
      (%not-a-context-value 'cordis:fiber-state fiber "Cordis fiber")))

;;; ---------------------------------------------------------------------------
;;; Plain functions: replace, keeping the original
;;; ---------------------------------------------------------------------------

(defun install-cordis-bridge ()
  "Divert the Cordis operations whose argument may be a host value.

Each wrapper keeps the original function and delegates every value this profile
does not own.  Installing twice is a no-op; installing again after a Cordis
reload wraps the new definitions.  The generic-function methods above are
installed with the file and survive a reload."
  (macrolet ((wrap (name lambda-list &body body)
               `(%install-wrapper ',name
                  (lambda (original)
                    (lambda ,lambda-list
                      ,@body)))))
    (wrap cordis:context-get (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'%host-context-get ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:context-effect (ctx execute &optional (label "anonymous"))
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-effect ctx execute label)
          (funcall original ctx execute label)))
    (wrap cordis:context-on (ctx name callback &key prepend global)
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-on ctx name callback
                                                 :prepend prepend :global global)
          (funcall original ctx name callback :prepend prepend :global global)))
    (wrap cordis:context-once (ctx name callback &key prepend global)
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-once ctx name callback
                                                    :prepend prepend :global global)
          (funcall original ctx name callback :prepend prepend :global global)))
    (wrap cordis:context-plugin (ctx plugin &optional config)
      (if (%host-context-p ctx)
          (%host-context-plugin ctx plugin config)
          (funcall original ctx plugin config)))
    (wrap cordis:context-inject (ctx dependencies callback)
      (if (%host-context-p ctx)
          (%host-context-inject ctx dependencies callback)
          (funcall original ctx dependencies callback)))
    (wrap cordis:context-provide (ctx name value &optional check)
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-provide ctx name value check)
          (funcall original ctx name value check)))
    (wrap cordis:context-set (ctx name value)
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-set ctx name value)
          (funcall original ctx name value)))
    (wrap cordis:context-logger (ctx &optional name)
      (if (%host-context-p ctx)
          (eikonal.harness.native.host:context-logger ctx name)
          (funcall original ctx name)))
    (wrap cordis:context-emit (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'eikonal.harness.native.host:context-emit ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:context-parallel (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'eikonal.harness.native.host:context-parallel ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:context-serial (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'eikonal.harness.native.host:context-serial ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:context-bail (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'eikonal.harness.native.host:context-bail ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:context-waterfall (ctx name &rest arguments)
      (if (%host-context-p ctx)
          (apply #'eikonal.harness.native.host:context-waterfall ctx name arguments)
          (apply original ctx name arguments)))
    (wrap cordis:events-dispatch (bus mode name args context)
      (if (%host-bus-p bus)
          (eikonal.harness.native.host:events-dispatch bus mode name args context)
          (funcall original bus mode name args context)))
    (wrap cordis:context-p (value)
      (if (%host-context-p value)
          t
          (funcall original value)))
    (wrap cordis:context-extend (ctx &rest overrides)
      (if (%host-context-p ctx)
          (apply #'%host-context-extend ctx overrides)
          (apply original ctx overrides)))
    (wrap cordis:reflect-get (reflect ctx name &rest arguments)
      (if (eq reflect :host-context-reflect)
          nil
          (apply original reflect ctx name arguments)))
    (wrap cordis:fiber-assert-active (fiber)
      (if (%host-fiber-p fiber)
          (eikonal.harness.native.host:fiber-assert-active fiber)
          (funcall original fiber)))
    (wrap cordis:fiber-await (fiber)
      (if (%host-fiber-p fiber)
          (eikonal.harness.native.host:fiber-await fiber)
          (funcall original fiber)))
    (wrap cordis:fiber-dispose (fiber)
      (if (or (%host-fiber-p fiber) (%host-context-p fiber))
          (eikonal.harness.native.host:fiber-dispose fiber)
          (funcall original fiber)))
    (wrap cordis:logger-warn (logger control &rest arguments)
      (if (%host-logger-p logger)
          (apply #'eikonal.harness.native.host:logger-warn logger control arguments)
          (apply original logger control arguments)))
    (wrap cordis:logger-error (logger control &rest arguments)
      (if (%host-logger-p logger)
          (apply #'eikonal.harness.native.host:logger-error logger control arguments)
          (apply original logger control arguments)))
    (wrap cordis:logger-info (logger control &rest arguments)
      (if (%host-logger-p logger)
          (apply #'eikonal.harness.native.host:logger-info logger control arguments)
          (apply original logger control arguments)))
    (wrap cordis:logger-debug (logger control &rest arguments)
      (if (%host-logger-p logger)
          (apply #'eikonal.harness.native.host:logger-debug logger control arguments)
          (apply original logger control arguments))))
  t)

(install-cordis-bridge)
