;;;; projection.lisp --- the durable working directory as a session projection
;;;;
;;;; Port of the `sessionProjections.register' call in
;;;; `packages/session/working-directory/src/index.ts'.  The unit folds the one
;;;; event the service commits and starts from the immutable Session header, so a
;;;; cold reader gets the effective directory without activating an Agent.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The state schema is a predicate
;;;;     `zod.string().min(1).refine(isAbsolute).nullable()' becomes
;;;;     DIRECTORY-OR-NULL-P: one non-empty absolute string, or NIL for "no value
;;;;     recorded yet".  The schema library has no nullable-string builder, and the
;;;;     original's schema exists to refuse a corrupt fold, which the predicate
;;;;     states directly.

(in-package #:eikonal.harness.native.working-directory)

(alexandria:define-constant +working-directory-projection-key+ "workingDirectory"
  :test #'equalp
  :documentation "The projection key the effective directory is served under.

A string, because it is an object key on the wire and a column in the durable
projection cache; the port keeps the original's spelling.")

(defun directory-or-null-p (value)
  "Answer VALUE when it is a non-empty absolute path string or NIL, else signal.

Used as the unit's state and wire-view schema, which the registry calls as
`(funcall schema value)' before seeding a fold or serving a client snapshot."
  (unless (or (null value)
              (and (stringp value)
                   (plusp (length value))
                   (absolute-path-p value)))
    (error 'working-directory-error :code :working-directory-state-shape))
  value)

(defun working-directory-projection-definition ()
  "A fresh projection unit for the effective session working directory.

INIT reads the immutable header: a Session created in a directory starts there, and
one with no recorded project starts empty.  APPLY folds exactly one event type and
answers the same state reference for every other event, which is the contract the
registry's no-op detection relies on."
  (make-projection-definition
   :key +working-directory-projection-key+
   :state-schema #'directory-or-null-p
   :init (lambda (header inherited-event-count)
           (declare (ignore inherited-event-count))
           (session-header-cwd header))
   :apply (lambda (state event)
            (if (eq (event-type event) :working-directory/change)
                (working-directory-change-event-cwd event)
                state))
   :wire-view-schema #'directory-or-null-p
   :wire-view #'identity
   :state-version 1))
