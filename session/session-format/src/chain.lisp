;;;; chain.lisp --- the adjacent plan and its streaming compiler
;;;;
;;;; Port of packages/session/session-format/src/chain.ts.
;;;;
;;;; The pure half of the format machinery.  One declaration per adjacent version
;;;; pair compiles into a unique, gap-free chain, and one decoded source artifact
;;;; compiles into a stream of stateful stages that consume physical rows once and
;;;; emit settled current events.  Nothing here reads or writes a file, and no
;;;; stage is shared between restores: the state belongs to one unfinished stream.
;;;;
;;;; One rule is load-bearing.  A source cut may be unknown until EOF, so a stage
;;;; either declares the target cut before any row arrives or derives it from the
;;;; events it emits; a stage that declares one and then answers a different one
;;;; at finish is refused, because a cut that moves under a reader is a cut no
;;;; reader can have used.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The stage input is a plist
;;;;     `createStage({sourceHeader, targetHeader, sourceInheritedEventCount,
;;;;     sourceKind})' is one object literal upstream and one plist here, which is
;;;;     how this port spells a value with no behaviour.  `sourceKind' is
;;;;     `:DECODED' for the first edge and `:TRANSFORMED' for every later one.
;;;;   The two restore classes are one structure
;;;;     Upstream's `ChainedMigrationContext' and `CompiledSessionFormatMigration
;;;;     Stream' are the same here, and the stream's `input' is the first link
;;;;     rather than a separate object: `emitEvent' on the stream forwards to it,
;;;;     which is exactly what the original's `this.input.emitEvent' does.
;;;;   A stage's predeclared cut is compared with EQL
;;;;     `headerInheritedEventCount !== targetCut' is a reference comparison that
;;;;     a missing answer satisfies as `undefined'.  EQL compares numbers by
;;;;     value and accepts NIL, so a stage that answers nothing is caught by the
;;;;     stream's final count check rather than by a type error here.
;;;;   A non-Error refusal has no separate path
;;;;     The original renders `error.message' for an Error and `String(error)'
;;;;     otherwise; see %DETAIL for what that becomes here.

(in-package #:eikonal.harness.session.session-format)

;;; ---------------------------------------------------------------------------
;;; One validated declaration
;;; ---------------------------------------------------------------------------

(defun define-session-format-migration (migration)
  "Validate and detach one adjacent migration declaration.

NAME must be a non-empty string and the two versions must be adjacent, because
the plan is a chain of exact edges and a span would leave the intermediate
versions unreadable.  The answer is a copy: a caller that keeps its own
declaration cannot change what the chain compiled."
  (let ((name (session-format-migration-name migration)))
    (unless (and (stringp name) (plusp (length name)))
      (error 'session-format-error
             :message "Session migration name must be a non-empty string"))
    (let ((from (session-format-version (session-format-migration-from-version migration)
                                        (format nil "~a fromVersion" name)))
          (to (session-format-version (session-format-migration-to-version migration)
                                      (format nil "~a toVersion" name))))
      (unless (eql to (1+ from))
        (error 'session-format-error
               :message (format nil "~a must declare adjacent v~d->v~d" name from (1+ from))))
      (copy-session-format-migration migration))))

;;; ---------------------------------------------------------------------------
;;; The plan
;;; ---------------------------------------------------------------------------

(defun create-session-format-chain (&key current-version migrations restore-current-header)
  "Compile a unique, complete adjacent migration chain.

CURRENT-VERSION is the version every supported header migrates to.  MIGRATIONS is
one declaration per adjacent pair; a duplicate edge, a duplicate name, a missing
pair, and an edge beyond the current version are all refused here rather than at
the first restore, because a plan that cannot be compiled cannot be used.  A
missing pair is an unsupported-migration refusal — the artifact is readable, this
build just cannot reach the current format from it.

RESTORE-CURRENT-HEADER restores and validates a detached current header without
reading event bodies, and is called as (FUNCALL … HEADER)."
  (let ((current (session-format-version current-version "current Session format version"))
        (by-from (make-hash-table :test #'eql))
        (names (make-hash-table :test #'equal))
        (ordered '()))
    (dolist (candidate migrations)
      (let* ((migration (define-session-format-migration candidate))
             (from (session-format-migration-from-version migration))
             (to (session-format-migration-to-version migration))
             (name (session-format-migration-name migration)))
        (when (gethash from by-from)
          (error 'session-format-error
                 :message (format nil "Session migration v~d->v~d is duplicated" from to)))
        (when (gethash name names)
          (error 'session-format-error
                 :message (format nil "Session migration name ~s is duplicated" name)))
        (setf (gethash from by-from) migration)
        (setf (gethash name names) t)))
    (loop for version from 0 below current
          for migration = (gethash version by-from)
          do (unless migration
               (error 'session-format-unsupported-migration-error
                      :message (format nil "Session migration v~d->v~d is missing"
                                       version (1+ version))))
             (push migration ordered))
    (unless (= (hash-table-count by-from) (length ordered))
      (let ((invalid (loop for version being the hash-keys of by-from
                           when (>= version current) return version)))
        (error 'session-format-error
               :message (format nil "Session migration from v~d does not lead to current v~d"
                                invalid current))))
    (%make-session-format-chain :current-version current
                                :migrations (coerce (nreverse ordered) 'vector)
                                :restore-current-header restore-current-header)))

(defun %plan (chain from-version)
  "The migrations CHAIN needs for a stored FROM-VERSION, in ascending order.

A version newer than this build writes is refused before the plan is cut, so the
answer is never a plan that silently ends short of the current format.

A LIST, not the vector the chain holds: the original's `slice' answers an array
because that is its one sequence type, while both callers here walk the plan in
order and a Common Lisp `dolist' is what walks an ordered run of stages."
  (let ((from (session-format-version from-version "stored Session format version")))
    (when (> from (session-format-chain-current-version chain))
      (error 'session-format-unsupported-migration-error
             :message (format nil "stored Session uses newer format v~d; this build writes v~d"
                              from (session-format-chain-current-version chain))))
    (coerce (subseq (session-format-chain-migrations chain) from) 'list)))

;;; ---------------------------------------------------------------------------
;;; One edge applied to a header
;;; ---------------------------------------------------------------------------

(defun %throw-unsupported-refusal (migration condition &optional (subject "Session"))
  "Re-signal CONDITION as an unsupported-migration refusal of MIGRATION's edge.

A refusal that is already an unsupported-migration error passes through as
itself: the original rethrows it unchanged, so a nested edge's own message
survives instead of being wrapped in the outer edge's."
  (if (typep condition 'session-format-unsupported-migration-error)
      (error condition)
      (error 'session-format-unsupported-migration-error
             :message (format nil "~a refuses this format v~d ~a: ~a"
                              (session-format-migration-name migration)
                              (session-format-migration-from-version migration)
                              subject
                              (%detail condition))
             :cause condition)))

(defun %advance-header (migration source)
  "Apply MIGRATION's header conversion to SOURCE and validate the answer.

Both the conversion and the target-header validation are wrapped, so a policy
refusal reaches the caller as unsupported rather than as a failure of this build.
The version check is not wrapped: an edge that answers the wrong version is a
defect in the edge, not a policy about the artifact."
  (let* ((name (session-format-migration-name migration))
         (target (handler-case
                     (funcall (session-format-migration-migrate-header migration)
                              (snapshot-session-format-header
                               source (format nil "~a header input" name)))
                   (error (condition) (%throw-unsupported-refusal migration condition "Session header"))))
         (current (snapshot-session-format-header target (format nil "~a header output" name)))
         (expected (session-format-migration-to-version migration)))
    (unless (eql (getf current :version) expected)
      (error 'session-format-error
             :message (format nil "~a header returned v~d; expected v~d"
                              name (getf current :version) expected)))
    (handler-case
        (funcall (session-format-migration-validate-target-header migration) current)
      (error (condition) (%throw-unsupported-refusal migration condition "Session header")))
    current))

(defun session-format-chain-migrate-header (chain source)
  "Convert one supported header to the current logical representation.

Every edge's header conversion runs in order, then the caller's current-header
restorer runs last and must answer the current version.  No event body is read,
which is what makes this usable for a header-only classification."
  (let ((current (snapshot-session-format-header source "stored Session header")))
    (dolist (migration (%plan chain (getf current :version)))
      (setf current (%advance-header migration current)))
    (setf current (snapshot-session-format-header
                   (funcall (session-format-chain-restore-current-header chain) current)
                   "current Session header restoration"))
    (unless (eql (getf current :version) (session-format-chain-current-version chain))
      (error 'session-format-error
             :message (format nil "current Session header restorer returned v~d; expected v~d"
                              (getf current :version)
                              (session-format-chain-current-version chain))))
    current))

;;; ---------------------------------------------------------------------------
;;; The compiled stream
;;; ---------------------------------------------------------------------------

(defstruct (chained-context (:constructor %make-chained-context (migration stage output)))
  "One compiled link: a migration, its stage, and the context behind it.

Upstream's `ChainedMigrationContext'.  Emitting into a link transforms the item
and passes it to the next link, and the failure of either is attributed to this
link's migration, which is the only place that knows which edge refused."
  (migration nil)
  (stage nil)
  (output nil))

(defmethod emit-event ((context chained-context) event)
  "Transform one source event and deliver every settled target item downstream."
  (handler-case
      (funcall (session-format-migration-stage-transform-event (chained-context-stage context))
               event (chained-context-output context))
    (error (condition)
      (%throw-unsupported-refusal (chained-context-migration context) condition)))
  nil)

(defmethod emit-run ((context chained-context) run)
  "Transform one compact source run without expanding it first.

A stage that has no handler for the run's type must pass it on with EMIT-RUN
rather than expanding it, which is what keeps a codec's own compaction
worthwhile."
  (handler-case
      (funcall (session-format-migration-stage-transform-run (chained-context-stage context))
               run (chained-context-output context))
    (error (condition)
      (%throw-unsupported-refusal (chained-context-migration context) condition)))
  nil)

(defun %chained-context-finish (context)
  "Settle one link and answer its exact target cut.

A cut the stage declared before any row arrived must agree with the one it
answers now; disagreement means the stage emitted a different number of events
than it promised, which would leave a reader with a cut that names the wrong
position in the target log."
  (let* ((migration (chained-context-migration context))
         (stage (chained-context-stage context))
         (target (handler-case
                     (funcall (session-format-migration-stage-finish stage)
                              (chained-context-output context))
                   (error (condition) (%throw-unsupported-refusal migration condition))))
         (predeclared (session-format-migration-stage-header-inherited-event-count stage)))
    (when (and predeclared (not (eql predeclared target)))
      (error 'session-format-error
             :message (format nil "~a changed its predeclared inherited cut"
                              (session-format-migration-name migration))))
    target))

(defun session-format-chain-create-stream (chain source-header source-cut output)
  "Compile the complete migration stage chain for one decoded source artifact.

SOURCE-CUT is the inherited prefix length in source coordinates, or NIL while it
is still unknown.  OUTPUT is the sink the last stage emits into — the restore's
collector — and is also the sink when no migration is needed, because a source
already at the current version compiles to a stream with no stages.

Every stage is built here, before the first row is read, so a source this build
cannot migrate at all fails at the open rather than halfway through the log."
  (let* ((header source-header)
         (validated-source-cut (and source-cut
                                    (session-format-count source-cut
                                                          "Session inherited event count")))
         (inherited-event-count validated-source-cut)
         (entries '()))
    (dolist (migration (%plan chain (getf header :version)))
      (let* ((target-header (%advance-header migration header))
             (stage (handler-case
                        (funcall (session-format-migration-create-stage migration)
                                 (list :source-header header
                                       :target-header target-header
                                       :source-inherited-event-count inherited-event-count
                                       :source-kind (if entries :transformed :decoded)))
                      (error (condition) (%throw-unsupported-refusal migration condition)))))
        (setf header target-header)
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; migration rather than copied once per migration.  The nil test above
        ;; still tells the first stage from the rest.
        (push (cons migration stage) entries)
        (setf inherited-event-count
              (session-format-migration-stage-header-inherited-event-count stage))))
    (setf entries (nreverse entries))
    (let* ((count (length entries))
           (stages (make-array count))
           (downstream output))
      ;; Built back to front so each link already knows what is behind it: the
      ;; last stage emits into OUTPUT and every earlier one into the next link.
      (loop for offset from 0 below count
            for entry = (nth (- count offset 1) entries)
            do (let ((context (%make-chained-context (car entry) (cdr entry) downstream)))
                 (setf (aref stages (- count offset 1)) context)
                 (setf downstream context)))
      (%make-session-format-migration-stream
       :header header
       :source-inherited-event-count validated-source-cut
       :stages stages
       :input downstream))))

(defmethod emit-event ((stream session-format-migration-stream) event)
  "Deliver one source event to the first compiled link."
  (emit-event (session-format-migration-stream-input stream) event))

(defmethod emit-run ((stream session-format-migration-stream) run)
  "Deliver one compact source run to the first compiled link."
  (emit-run (session-format-migration-stream-input stream) run))

(defun session-format-migration-stream-finish (stream)
  "Settle every migration stage and answer the exact current inherited cut.

The links settle in ascending order, so each one's trailing items cascade through
the ones behind it before those settle in turn; the answer is the last link's,
because that one names the cut in current coordinates."
  (let ((inherited (session-format-migration-stream-source-inherited-event-count stream)))
    (loop for context across (session-format-migration-stream-stages stream)
          do (setf inherited (%chained-context-finish context)))
    (session-format-count inherited "finished Session inherited event count")))
