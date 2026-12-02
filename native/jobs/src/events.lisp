;;;; events.lisp --- the registry's job event stream
;;;;
;;;; Port of `JobEvents' in `packages/jobs/jobs/src/types.ts' and the dispatch in
;;;; `index.ts'.
;;;;
;;;; Differences from the original:
;;;;   A subscription is a listener cons
;;;;     A listener is `(:filter … :listener FUNCTION)'; subscribing answers a disposer
;;;;     function, as the original's `() => void' does.
;;;;   A scope filter is answered by the stream's own predicate
;;;;     `{ owners: "scope" }' delivers the owners composed under the subscribing
;;;;     context, which this port states as `OWNER-IN-SCOPE-P', a function of the owner
;;;;     the stream calls.  `(:owners :all)' and `(:owner SESSION-ID)' need no such
;;;;     predicate.
;;;;   A failing listener is contained
;;;;     The original's callbacks are "contained by the registry, never awaited"; one
;;;;     listener's error must not stop the rest, so each call is guarded.

(in-package #:eikonal.harness.native.jobs)

(defstruct (job-event-stream (:constructor make-job-event-stream
                                 (&key (owner-in-scope-p (constantly nil)))))
  "One registry's subscribers and their filters."
  (listeners '())
  (disposed-p nil)
  (owner-in-scope-p (constantly nil) :read-only t))

(defun %unowned-owner-p (event)
  (null (getf event :owner)))

(defun event-matches-p (stream filter event)
  "Whether FILTER delivers EVENT.

An owner filter delivers that owner's jobs plus every unowned job, which is the set
that session can see; `:all' delivers everything; `:scope' asks the stream's own
predicate."
  (case (getf filter :kind)
    (:owner
     (let ((owner (getf filter :owner))
           (event-owner (getf event :owner)))
       (or (%unowned-owner-p event) (equal owner event-owner))))
    (:scope
     (let ((event-owner (getf event :owner)))
       (or (%unowned-owner-p event)
           (and event-owner (funcall (job-event-stream-owner-in-scope-p stream) event-owner)))))
    (:all t)
    (t nil)))

(defun job-events-subscribe (stream filter listener)
  "Listen to STREAM's events matching FILTER, answering a disposer.

No listener runs after the stream is disposed."
  (let ((entry (list :filter filter :listener listener)))
    (setf (job-event-stream-listeners stream)
          (append (job-event-stream-listeners stream) (list entry)))
    (lambda ()
      (setf (job-event-stream-listeners stream)
            (remove entry (job-event-stream-listeners stream) :test #'eq))
      nil)))

(defun job-events-publish (stream event)
  "Dispatch EVENT to every matching listener, answering how many ran.

Dispatch is synchronous and each listener's failure is contained: one listener's
error never stops another's delivery."
  (if (job-event-stream-disposed-p stream)
      0
      (let ((count 0))
      (dolist (entry (copy-list (job-event-stream-listeners stream)))
        (when (event-matches-p stream (getf entry :filter) event)
          (incf count)
          (handler-case (funcall (getf entry :listener) event)
            (error (cause)
              ;; One listener's failure is the stream's documented isolation,
              ;; but it is not silent: a handler-bind around publish sees the
              ;; typed notification, and the remaining listeners still run.
              (signal 'job-event-listener-failed
                      :event event :cause cause))))
        count))))

(defun job-events-dispose (stream)
  "Stop delivering events from STREAM."
  (setf (job-event-stream-disposed-p stream) t
        (job-event-stream-listeners stream) '())
  t)
