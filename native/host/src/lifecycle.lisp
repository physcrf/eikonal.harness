;;;; lifecycle.lisp --- mounting services, ordering, rollback, reload
;;;;
;;;; A host mounts the same objects the native service protocol defines.  The
;;;; service's declared DEPENDENCIES are the start order: a batch is sorted so
;;;; every dependency starts before its dependent, a batch that cannot be sorted
;;;; is refused before anything starts, and a failure mid-batch deactivates what
;;;; already started in reverse.
;;;;
;;;; Mounting a single service checks the same dependency contract.  Its
;;;; ACTIVATE runs inside an effect frame, so everything it registers —
;;;; listeners, provisions, arbitrary effects — is rolled back if it signals,
;;;; even though the service was handed the surrounding context rather than a
;;;; private one.

(in-package #:eikonal.harness.native.host)

(defun %service-order (context services)
  "SERVICES sorted so every dependency precedes its dependent.

CONTEXT is where dependencies outside the batch are resolved.  Signals
MISSING-DEPENDENCY, SERVICE-NOT-ACTIVE, DUPLICATE-SERVICE, or DEPENDENCY-CYCLE
before any activation happens."
  (let ((by-name (make-hash-table :test 'equal))
        (seen (make-hash-table :test 'equal))
        (order '()))
    (dolist (service services)
      (let ((name (service-name service)))
        (when (gethash name by-name)
          (error 'duplicate-service :name name))
        (setf (gethash name by-name) service)))
    (labels ((visit (service path)
               (let ((name (service-name service)))
                 (case (gethash name seen)
                   (:done nil)
                   (:visiting
                    (error 'dependency-cycle
                           :services (reverse (cons name path))))
                   (otherwise
                    (setf (gethash name seen) :visiting)
                    (dolist (dependency (service-dependencies service))
                      (let ((other (gethash dependency by-name)))
                        (if other
                            (visit other (cons name path))
                            (multiple-value-bind (value present)
                                (%lookup-service context dependency)
                              (declare (ignore value))
                              (unless present
                                (error 'missing-dependency
                                       :service name
                                       :dependency dependency))
                              (let ((dependency-service
                                      (context-service context dependency)))
                                (when (and (service-p dependency-service)
                                           (not (service-active-p dependency-service)))
                                  (error 'service-not-active
                                         :service dependency)))))))
                    (setf (gethash name seen) :done)
                    (push service order))))))
      (dolist (service services) (visit service '()))
      (nreverse order))))

(defun %mount-failure (service cause)
  "The condition a failed activation of SERVICE is reported as."
  (make-condition 'service-activation-failed
                  :service (service-name service)
                  :cause cause))

(defun context-mount-service (context service)
  "Register and activate SERVICE, in that order.

The service's dependencies must already be visible and active from CONTEXT; a
missing or inactive one is refused before the service is registered.  A failure
in ACTIVATE rolls the service back — its frame's effects, then DEACTIVATE, then
the registration — records the failure on CONTEXT's fiber, and signals
SERVICE-ACTIVATION-FAILED."
  (unless (service-p service)
    (error 'host-error
           :message (format nil "~s is not a native service" service)))
  (let* ((fiber (context-fiber context))
         (name (service-name service)))
    (fiber-assert-active fiber)
    (when (nth-value 1 (%local-service context name))
      (error 'duplicate-service :name name))
    (dolist (dependency (service-dependencies service))
      (multiple-value-bind (value present)
          (%lookup-service context dependency)
        (declare (ignore value))
        (unless present
          (error 'missing-dependency :service name :dependency dependency))
        (let ((dependency-service (context-service context dependency)))
          (when (and (service-p dependency-service)
                     (not (service-active-p dependency-service)))
            (error 'service-not-active :service dependency)))))
    ;; From here on the service is registered and owns a cleanup record.
    (setf (gethash name (context-service-table context)) service)
    (setf (service-owner service) context)
    (let* ((frame (make-effect-frame))
           (mount (make-mount-record :context context :service service :frame frame)))
      (push mount (fiber-cleanups fiber))
      (push mount (fiber-mounts fiber))
      (setf (fiber-state fiber) :loading)
      (let ((*effect-frame* frame))
        (handler-case
            (progn
              (activate service)
              (setf (service-active-p service) t)
              (setf (fiber-state fiber) :active))
          (error (cause)
            (setf (service-active-p service) nil)
            ;; Effects first, then the service's own teardown, matching the
            ;; order a completed mount is disposed in.  The registration is
            ;; withdrawn even when the teardown itself signals.
            (unwind-protect
                 (progn
                   (ignore-errors (%run-effect-frame frame))
                   (ignore-errors (deactivate service)))
              (%unregister-service context service))
            (setf (fiber-cleanups fiber)
                  (remove mount (fiber-cleanups fiber) :test #'eq)
                  (fiber-mounts fiber)
                  (remove mount (fiber-mounts fiber) :test #'eq)
                  (fiber-state fiber) :failed
                  (fiber-error fiber) (%mount-failure service cause))
            (error (%mount-failure service cause))))))
    service))

(defun context-mount-services (context services)
  "Register and activate SERVICES in dependency order.

A failure rolls back every service this call started, in reverse, and re-signals
the failure.  Answers the mounted services in start order."
  (let* ((order (%service-order context services))
         (started '()))
    (handler-case
        (progn
          (dolist (service order)
            (context-mount-service context service)
            (push service started))
          (nreverse started))
      (error (condition)
        (dolist (service started)
          (ignore-errors (context-unmount-service context service)))
        (error condition)))))

(defun context-unmount-service (context service)
  "Deactivate SERVICE and withdraw its registration.

Answers T when SERVICE was mounted on CONTEXT, NIL when it was not.  Idempotent.
The context's fiber state is left alone: a recorded activation failure is the
scope's history, and batch rollback must not erase it while unmounting a sibling."
  (let* ((fiber (context-fiber context))
         (mount (find service (fiber-mounts fiber)
                      :key #'mount-record-service :test #'eq)))
    (unless mount
      (return-from context-unmount-service nil))
    (ignore-errors (%run-mount mount))
    (setf (fiber-mounts fiber) (remove mount (fiber-mounts fiber) :test #'eq)
          (fiber-cleanups fiber) (remove mount (fiber-cleanups fiber) :test #'eq))
    ;; A failure stays recorded on the fiber: unmounting a sibling during batch
    ;; rollback must not erase it, and a caller that wants to retry mounts into
    ;; a fresh scope rather than pretending the failure never happened.
    t))

(defun context-reload (context name)
  "Reload the active service registered as NAME.

The object identity is preserved by RELOAD-SERVICE, so a dependent that captured
the instance keeps working.  A failure leaves the service registered but
inactive, records it on the context's fiber, and re-signals: a half-reloaded
service must not keep claiming to be active."
  (let ((service (context-service context name)))
    (unless (and (service-p service) (service-active-p service))
      (error 'service-not-active :service name))
    (handler-case
        (reload-service service)
      (error (condition)
        (setf (service-active-p service) nil)
        (let ((fiber (context-fiber context)))
          (setf (fiber-state fiber) :failed
                (fiber-error fiber) condition))
        (error condition)))))
