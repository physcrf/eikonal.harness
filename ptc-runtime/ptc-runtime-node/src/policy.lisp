;;;; policy.lisp --- process invalidation after a file-policy change
;;;;
;;;; Port of `packages/ptc-runtime/ptc-runtime-node/src/policy-processes.ts': a retained Node
;;;; process was started under one sandbox mode; when the session's mode changes, that process
;;;; must be released before another program runs, or a program would execute under a policy its
;;;; owner already revoked.
;;;;
;;;; Differences from the original:
;;;;   The processes are a list of plists
;;;;     `(:session-id … :mode … :release FN :invalidated-p B [:cleanup-result …])'.
;;;;   Cleanup is synchronous and cached
;;;;     The original caches the release promise so a second wait does not release twice, and
;;;;     clears the cache on failure so the release stays retryable.  A cached result does the
;;;;     same here: a failure is forgotten, a success is kept.

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime-node)

(defstruct (policy-processes (:constructor make-policy-processes))
  "The processes a mode change can invalidate."
  (processes '()))

(defun policy-process-count (processes)
  "How many processes are tracked."
  (length (policy-processes-processes processes)))

(defun policy-process-register (processes &key session-id mode release)
  "Track one process until its owner confirms cleanup, answering a removal function.

A process with no session is not tracked: there is no mode to invalidate it from."
  (if (null session-id)
      (lambda () nil)
      ;; Every member exists from the start: SETF GETF on an absent key rebinds the plist,
      ;; so the struct would keep an object the local no longer names (and `remove` would
      ;; miss it).
      (let ((process (list :session-id session-id :mode mode :release release
                           :invalidated-p nil :cleanup-result nil)))
        (setf (policy-processes-processes processes)
              (append (policy-processes-processes processes) (list process)))
        (lambda ()
          (setf (policy-processes-processes processes)
                (remove process (policy-processes-processes processes) :test #'eq))
          nil))))

(defun %release (processes process)
  "Release PROCESS once, caching success and forgetting failure.

A second wait must not release a process twice — the underlying cleanup may not be idempotent
from the outside — while a failed release must stay retryable, or the policy would deadlock the
session behind a transient error."
  (when (getf process :cleanup-result)
    (return-from %release (getf process :cleanup-result)))
  (let ((result (handler-case (progn (funcall (getf process :release)) :released)
                  (error (condition) (cons :failed condition)))))
    (if (eq result :released)
        (progn
          (setf (getf process :cleanup-result) :released)
          (setf (policy-processes-processes processes)
                (remove process (policy-processes-processes processes) :test #'eq))
          :released)
        ;; A failure is not cached, so the next wait retries it.
        (error (cdr result)))))

(defun policy-process-invalidate-for-mode-change (processes session-id new-mode)
  "Invalidate every tracked process of SESSION-ID that ran under a different mode.

Answers the processes that were invalidated, in tracking order.  A process whose mode already
matches the new one is left alone: it is still running under the policy its owner now holds."
  (let ((invalidated '()))
    (dolist (process (policy-processes-processes processes))
      (when (and (equal (getf process :session-id) session-id)
                 (not (eq (getf process :mode) new-mode)))
        (setf (getf process :invalidated-p) t)
        (push process invalidated)))
    (nreverse invalidated)))

(defun policy-process-wait (processes session-id)
  "Release SESSION-ID's invalidated processes, answering how many were released.

A failed release is re-signalled: the caller must not admit another program while an old one
still runs under a revoked policy."
  (let ((released 0))
    (dolist (process (copy-list (policy-processes-processes processes)))
      (when (and (getf process :invalidated-p)
                 (equal (getf process :session-id) session-id))
        (%release processes process)
        (incf released)))
    released))
