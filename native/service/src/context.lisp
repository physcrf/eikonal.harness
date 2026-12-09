;;;; context.lisp --- the composition root's service table
;;;;
;;;; The context owns three things and nothing else: the name -> instance table,
;;;; the start order derived from dependencies, and whether it is started.
;;;; Registration is explicit (the composition root constructs the objects), so
;;;; there is no factory lookup and no string resolution.

(in-package #:eikonal.harness.native.service)

(defclass service-context ()
  ((services :initform (make-hash-table :test #'eq) :reader context-table)
   (order :initform '() :accessor context-order)
   (started-p :initform nil :accessor context-started-p))
  (:documentation
   "A started-or-not set of services, keyed by SERVICE-NAME."))

(defun make-service-context (&key services)
  "A fresh context, optionally registered with SERVICES in order."
  (let ((context (make-instance 'service-context)))
    (dolist (service services context)
      (context-register context service))
    context))

(defun service-context-p (value)
  (typep value 'service-context))

(defun context-register (context service)
  "Register SERVICE under its name and answer it.

Registration is a composition-time act: a started context refuses new services so
the start order cannot be invalidated under a running tree."
  (when (context-started-p context)
    (error 'context-already-started))
  (let ((name (service-name service)))
    (when (nth-value 1 (gethash name (context-table context)))
      (error 'duplicate-service :name name))
    (setf (gethash name (context-table context)) service)
    (setf (service-owner service) context)
    service))

(defun context-service (context name &key (errorp t))
  "The service registered as NAME, or NIL when ERRORP is false."
  (multiple-value-bind (service present-p) (gethash name (context-table context))
    (if present-p
        service
        (when errorp
          (error 'unknown-service :name name)))))

(defun context-service-names (context)
  "Every registered name, sorted for a stable report."
  (sort (loop for name being the hash-keys of (context-table context)
              collect name)
        #'string< :key #'prin1-to-string))

(defun %visit-service (context service seen order path)
  "Depth-first visit, answering ORDER with SERVICE's dependencies appended.

The answer is returned rather than mutated: a PUSH into a parameter would only
rebind this frame's ORDER.  SEEN maps a name to :VISITING or :DONE; meeting
:VISITING again is the cycle."
  (let ((name (service-name service)))
    (case (gethash name seen)
      (:done order)
      (:visiting
       (error 'dependency-cycle
              :services (reverse (cons name path))))
      (otherwise
       (setf (gethash name seen) :visiting)
       (dolist (dependency (service-dependencies service))
         (let ((dependency-service (context-service context dependency :errorp nil)))
           (unless dependency-service
             (error 'missing-dependency :service name :dependency dependency))
           (setf order (%visit-service context dependency-service seen order
                                       (cons name path)))))
       (setf (gethash name seen) :done)
       (cons service order)))))

(defun %start-order (context)
  "The registered services in dependency-first order."
  (let ((seen (make-hash-table :test #'eq))
        (order '()))
    (maphash (lambda (name service)
               (declare (ignore name))
               (setf order (%visit-service context service seen order '())))
             (context-table context))
    (nreverse order)))

(defun %activate-service (service)
  "Activate SERVICE, offering the three recovery restarts when it fails.

RETRY-SERVICE re-enters activation (the service's DEACTIVATE contract is what makes
a partial attempt safe to retry).  SKIP-SERVICE leaves the service inactive and
lets the start continue, which an optional service uses to degrade.  ABORT-START
re-signals the original failure; the enclosing CONTEXT-START has already rolled
back what started.  Without a handler the condition propagates, so the no-handler
answer is exactly the rollback-and-error behaviour this function replaced."
  (let ((failure nil))
    (restart-case
        (handler-case (progn (activate service) :ok)
          (error (cause)
            (setf failure cause)
            (error 'service-activation-failed
                   :service (service-name service)
                   :cause cause)))
      (retry-service ()
        :report "Retry activating the service."
        (%activate-service service))
      (skip-service ()
        :report "Leave the service inactive and continue starting the rest."
        :skipped)
      (abort-start ()
        :report "Abort the start; already-started services are rolled back."
        (error failure)))))

(defun context-start (context)
  "Activate every service in dependency order.

A failure mid-start deactivates what already started, in reverse, and re-signals;
a half-started tree is never left running."
  (when (context-started-p context)
    (error 'context-already-started))
  (let ((order (%start-order context))
        (started '())
        (success nil))
    (unwind-protect
         (progn
           (dolist (service order)
             (unless (eq :skipped (%activate-service service))
               (setf (service-active-p service) t)
               (push service started)))
           (setf (context-order context) order
                 (context-started-p context) t)
           (setf success t)
           context)
      (unless success
        (dolist (service started)
          (setf (service-active-p service) nil)
          (handler-case (progn (deactivate service)) (error (condition) (declare (ignore condition)) nil)))))))

(defun context-stop (context)
  "Deactivate every started service in reverse dependency order.

Every service is attempted even when an earlier DEACTIVATE signals; the first
failure is re-signalled after the walk.  The context's order and started flag are
cleared in an unwind-protect, so a failed teardown cannot leave a half-stopped
tree advertised as started."
  (let ((order (context-order context))
        (failure nil))
    (unwind-protect
         (dolist (service (reverse order))
           (when (service-active-p service)
             ;; The service is no longer guaranteed to be running even when its
             ;; DEACTIVATE signals, so the flag is cleared on both paths.
             (setf (service-active-p service) nil)
             (handler-case (deactivate service)
               (error (condition)
                 (unless failure (setf failure condition))))))
      (setf (context-order context) '()
            (context-started-p context) nil))
    (when failure (error failure))
    context))

(defun context-reload (context name)
  "Reload the active service registered as NAME.

Kept on the context because the order matters: the service is still in its
started slot, so dependents observe one object across the swap."
  (let ((service (context-service context name)))
    (unless (service-active-p service)
      (error 'service-not-active :service name))
    (reload-service service)))
