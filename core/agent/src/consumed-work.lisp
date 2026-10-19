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
;;;; Differences from the original:
;;;;
;;;;   Reading an event is a call
;;;;     Upstream reads `event.type' and `event.data.turn' as properties; here
;;;;     they are EIKONAL.HARNESS.CORE.SESSION's readers, which is why this system depends on
;;;;     that package rather than importing its types alone.
;;;;   The two seen-turn sets are hash tables
;;;;     The original uses `Set<number>' for the turns that stepped and the turns
;;;;     that claimed; a hash table keyed by EQL is the same membership question,
;;;;     and the `delete' that both answers and removes is written as a read
;;;;     followed by REMHASH.
;;;;   The answer is a structure
;;;;     `{end?, droppedUnrun}' is a `CONSUMED-WORK' structure, so a caller reads
;;;;     the accounting turn with CONSUMED-WORK-END and cannot mistake an absent
;;;;     one for a turn number of zero.

(in-package #:eikonal.harness.core.agent)

(defstruct (consumed-work (:constructor %make-consumed-work (end dropped-unrun)))
  "How one agent log accounts for the work it consumed.

END is the latest closed turn that accounts for consumed work — one that entered
a model step, or one that claimed inbox input and then failed, was stopped, or
was rejected — or NIL when no turn closed over any work.

DROPPED-UNRUN is whether accepted work was cancelled out of the inbox, unrun,
after that turn.  It is the only account of input a cancellation took before any
turn could open over it: no `turn/end' describes it."
  (end nil)
  (dropped-unrun nil))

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
                (setf open (getf (event-data event) :turn)))
               (:step/start
                (setf (gethash (getf (event-data event) :turn) stepped) t))
               (:agent/inbox/spliced
                (let* ((data (event-data event))
                       (outcome (getf data :outcome))
                       (inserted (getf data :inserted)))
                  ;; A mutation that removed nothing claims nothing: the two
                  ;; reads the loop makes are the only ones that count, and both
                  ;; are stated as having removed something.
                  (when (%stated-key-p data :removed-count)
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
                (let* ((data (event-data event))
                       (turn (getf data :turn))
                       (reason (getf data :reason))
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
