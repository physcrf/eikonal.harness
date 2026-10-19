;;;; runtime.lisp --- fire-and-forget webhook rules
;;;;
;;;; Port of `packages/experimental/webhook/src/index.ts': the rule registry, the
;;;; delivery snapshot taken before dispatch, and the contained invocation that
;;;; teardown drains.
;;;;
;;;; Differences from the original:
;;;;   Invocations are synchronous
;;;;     A Lisp rule runs to completion inside DISPATCH, so the "active" set is a
;;;;     shape kept for teardown bookkeeping rather than live fibers.  A rule that
;;;;     wants asynchronous work must start it itself.
;;;;   Session creation is a caller-supplied function
;;;;     The original creates a Session through the workspace registry; here
;;;;     DISPATCH takes `:create-session', a function of (DELIVERY RULE-ID REQUEST),
;;;;     so the runtime has no dependency on packages this port has not ported.
;;;;   The payload is validated by round-trip
;;;;     `SNAPSHOT-JSON-VALUE' refuses a lossless-JSON failure; the same check is a
;;;;     `DEEP-EQUAL-JSON' round trip here.

(in-package #:eikonal.harness.experimental.webhook)

(defstruct (verified-webhook-delivery (:constructor make-verified-webhook-delivery
                                          (&key kind source delivery-id received-at payload)))
  "One authenticated provider delivery, before it is shared with any rule."
  (kind nil)
  (source nil)
  (delivery-id nil)
  (received-at nil)
  (payload nil))

(defun %non-empty-string-p (value)
  (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab) value)))))

(defun snapshot-delivery (delivery)
  "Validate DELIVERY and answer a detached copy.

Signals for a missing kind/source/id, a negative or non-integer receive time, or a
payload that does not survive a JSON round trip."
  (let ((kind (verified-webhook-delivery-kind delivery))
        (source (verified-webhook-delivery-source delivery))
        (id (verified-webhook-delivery-delivery-id delivery))
        (received (verified-webhook-delivery-received-at delivery))
        (payload (verified-webhook-delivery-payload delivery)))
    (unless (%non-empty-string-p kind)
      (error "webhook delivery kind must be a non-empty string"))
    (unless (%non-empty-string-p source)
      (error "webhook delivery source must be a non-empty string"))
    (unless (%non-empty-string-p id)
      (error "webhook delivery id must be a non-empty string"))
    (unless (and (integerp received) (not (minusp received)))
      (error "webhook delivery receivedAt must be a non-negative safe integer"))
    (unless (deep-equal-json payload payload)
      (error "webhook delivery must be lossless JSON"))
    (make-verified-webhook-delivery :kind kind :source source
                                    :delivery-id id :received-at received
                                    :payload payload)))

(defstruct (webhook-rule (:constructor make-webhook-rule (&key id kind run)))
  "One trusted programmatic rule: a unique id, a provider kind, and its callback."
  (id nil)
  (kind nil)
  (run nil))

(defstruct (rule-registration (:constructor make-rule-registration
                                (&key rule closing disposal)))
  "One effect-owned registration, plus the teardown it memoizes."
  (rule nil)
  (closing nil)
  (active '())
  (disposal nil))

(defstruct (webhook-runtime (:constructor make-webhook-runtime ()))
  "Fire-and-forget rule runtime: session creation is the one built-in action."
  (rules '())
  (closing nil))

(defun webhook-runtime-closing-p (runtime)
  (webhook-runtime-closing runtime))

(defun webhook-rule-count (runtime)
  (length (webhook-runtime-rules runtime)))

(defun %find-registration (runtime id)
  (cdr (assoc id (webhook-runtime-rules runtime) :test #'equal)))

(defun webhook-register (runtime rule)
  "Register RULE as an effect, answering its disposer.

The disposer hides the rule, refuses it further dispatches, and answers only after
its invocations are quiescent.  Signals when the runtime is closing, the rule is
malformed, or its id is already registered."
  (when (webhook-runtime-closing runtime)
    (error "webhook runtime is closing"))
  (let ((id (webhook-rule-id rule)))
    (unless (%non-empty-string-p id)
      (error "webhook rule id must be a non-empty string"))
    (unless (%non-empty-string-p (webhook-rule-kind rule))
      (error "webhook rule ~s kind must be a non-empty string" id))
    (unless (functionp (webhook-rule-run rule))
      (error "webhook rule ~s requires run()" id))
    (when (%find-registration runtime id)
      (error "webhook rule ~s is already registered" id))
    (let ((registration (make-rule-registration :rule rule)))
      ;; The memoized teardown: flag, hide, then drain.
      (let ((disposed nil))
        (setf (rule-registration-disposal registration)
              (lambda ()
                (unless disposed
                  (setf disposed t
                        (rule-registration-closing registration) t
                        (webhook-runtime-rules runtime)
                        (remove id (webhook-runtime-rules runtime)
                                :key #'car :test #'equal)))
                nil)))
      (setf (webhook-runtime-rules runtime)
            (append (webhook-runtime-rules runtime)
                    (list (cons id registration))))
      (lambda ()
        (funcall (rule-registration-disposal registration))
        nil))))

(defun %invocation-prefix (delivery id)
  (format nil "webhook: provider=~s source=~s delivery=~s rule=~s"
          (verified-webhook-delivery-kind delivery)
          (verified-webhook-delivery-source delivery)
          (verified-webhook-delivery-delivery-id delivery)
          id))

(defun webhook-dispatch (runtime delivery &key (create-session nil) (warn nil) (debug nil))
  "Start every currently matching rule and return before any callback settles.

DELIVERY is validated and snapshotted once.  A rule's failure is contained: a warn
sink hears it, unless the registration was disposed first, which only answers the
debug sink."
  (when (webhook-runtime-closing runtime)
    (error "webhook runtime is closing"))
  (let ((snapshot (snapshot-delivery delivery)))
    (dolist (entry (copy-list (webhook-runtime-rules runtime)))
      (let ((registration (cdr entry)))
        (unless (rule-registration-closing registration)
          (let ((rule (rule-registration-rule registration)))
            (when (equal (webhook-rule-kind rule) (verified-webhook-delivery-kind snapshot))
              (handler-case
                  (let ((request (funcall (webhook-rule-run rule) snapshot)))
                    (when request
                      (when create-session
                        (funcall create-session snapshot (webhook-rule-id rule) request))))
                (error (condition)
                  (let ((message (format nil "~a failed: ~a"
                                         (%invocation-prefix snapshot (webhook-rule-id rule))
                                         condition)))
                    (if (rule-registration-closing registration)
                        (when debug (funcall debug message))
                        (when warn (funcall warn message)))))))))))
    nil))

(defun webhook-close (runtime)
  "Stop the runtime: no further registration or dispatch, and every rule is gone."
  (setf (webhook-runtime-closing runtime) t)
  (dolist (entry (webhook-runtime-rules runtime))
    (funcall (rule-registration-disposal (cdr entry))))
  (setf (webhook-runtime-rules runtime) '())
  nil)
