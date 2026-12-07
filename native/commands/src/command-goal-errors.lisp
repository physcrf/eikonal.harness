;;;; errors.lisp --- the refusal the command module authors itself
;;;;
;;;; Port of the one unreachable `TypeError' in `goal/command-goal/src/index.ts':
;;;; a goal whose durable phase is `blocked' always carries the validated reason
;;;; the replay guarantees, so the renderer's guard is a backstop, not a path.
;;;; Upstream reaches for a bare `TypeError'; a class makes the refusal routable
;;;; and is what this port's conventions ask of a bare `error' with a string.

(in-package #:eikonal.harness.native.command-goal)

(define-condition goal-render-invariant-error (error)
  ()
  (:documentation
   "A blocked goal reached the renderer without the blocker reason the durable
replay always records.

The guard exists to fail loudly if that invariant is ever broken; it is
unreachable for every goal the goal service produces.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "blocked goal is missing its reason" stream))))
