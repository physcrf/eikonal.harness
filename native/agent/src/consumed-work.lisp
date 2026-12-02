;;;; consumed-work.lisp --- how one agent log accounts for the work it consumed
;;;;
;;;; Port of packages/core/agent/src/consumed-work.ts.
;;;;
;;;; The turn and step vocabulary alone cannot answer this.  A turn that stops
;;;; before its first step leaves a `turn/end' shaped exactly like the balanced
;;;; no-op turns a rejection or an empty claim produces, so reading turns in
;;;; isolation either credits cut-short work as finished or convicts every no-op.
;;;; The missing fact is the inbox's own record: every inbox mutation is logged
;;;; with `removedCount', and a cancellation is marked `outcome: canceled', which
;;;; separates a turn claiming its input from work being dropped unrun.
;;;;
;;;; CONSUMED-WORK is the legacy structure, imported and re-exported: a legacy
;;;; caller that reported one and a native caller that reports one answer the same
;;;; type, which is what lets a mixed consumer read it.
;;;;
;;;; Differences from the original: reading an event is a call; the two seen-turn
;;;; sets are EQL hash tables; the answer is a structure, so an absent accounting
;;;; turn cannot be mistaken for turn number zero.

(in-package #:eikonal.harness.native.agent)

(defun %stated-key-p (plist key)
  "Whether PLIST states KEY, whether or not the entry's value is NIL.

`getf' cannot answer this, and the difference is load-bearing here: a stated
`removedCount' of zero is a splice that removed nothing, while an absent one is a
mutation that claims nothing at all."
  (loop for (candidate) on plist by #'cddr
        thereis (eq candidate key)))

(defun %accounts-for-claim-p (reason)
  "Whether a turn that consumed input but never reached a step ends in a way that accounts for that input.

Only a `completed' end does not: it had nothing left to run once its claim was
rewritten away.  A `blocked' end is that input's ending too — the pre-step
rejection that produced it discarded the claimed messages, so the work it took
will never run.  An ending this build cannot name is treated as accounting for
it, because an unnameable ending over consumed input must not read as success."
  (not (eq (getf reason :kind) :completed)))

(defun fold-consumed-work (events)
  "Fold one agent log, or an owned suffix of one, into its account of consumed work.

EVENTS is a vector of session events.  One pass, and every input is the log
itself: no caller has to sample live state before cancelling, so a cancellation
issued by anyone — the owner's teardown, an ancestor's interrupt, an unloading
plugin — reads the same."
  (let ((stepped (make-hash-table :test #'eql))
        (claimed (make-hash-table :test #'eql))
        (open nil)
        (end nil)
        (dropped-unrun nil))
    (loop for index from 0 below (length events)
          for event = (aref events index)
          do (case (event-type event)
               (:turn/start
                (setf open (turn-start-event-turn event)))
               (:step/start
                (setf (gethash (step-start-event-turn event) stepped) t))
               (:agent/inbox/spliced
                (let ((outcome (inbox-spliced-event-outcome event))
                      (inserted (inbox-spliced-event-inserted event)))
                  ;; A mutation that removed nothing claims nothing: the two
                  ;; reads the loop makes are the only ones that count, and both
                  ;; are stated as having removed something.
                  (when (inbox-spliced-event-removed-count-present-p event)
                    (if (eq outcome :canceled)
                        ;; A replacement keeps the work pending under a new
                        ;; identity, so only a cancellation that leaves nothing
                        ;; behind drops it.
                        (when (zerop (length inserted))
                          (setf dropped-unrun t))
                        ;; Claims are the loop's own step-boundary reads, always
                        ;; inside a turn.
                        (when open
                          (setf (gethash open claimed) t))))))
               (:turn/end
                (let* ((turn (turn-end-event-turn event))
                       (reason (turn-end-event-reason event))
                       (was-stepped (gethash turn stepped))
                       (was-claimed (gethash turn claimed)))
                  (setf open nil)
                  (remhash turn stepped)
                  (remhash turn claimed)
                  (when (or was-stepped
                            (and was-claimed (%accounts-for-claim-p reason)))
                    (setf end event)
                    ;; Anything dropped before this turn closed is what its own
                    ;; ending reports; only a later drop is still unaccounted for.
                    (setf dropped-unrun nil))))
               (t nil)))
    (%make-consumed-work end dropped-unrun)))
