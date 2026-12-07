;;;; vocabulary.lisp --- the shapes crossing the job-registry seam
;;;;
;;;; Port of `jobs/jobs/src/types.ts' and `jobs/jobs/src/brand.ts'.  Both are types
;;;; only upstream, and most of what they declare is a shape of a plain object
;;;; rather than a thing with behavior.  Those members are recorded on the readers
;;;; below, which the registry and its consumer (the model-facing job tools) read.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   a lifecycle state          one of :running :stopping :completed :killed
;;;;                              :failed
;;;;   a terminal outcome         (:status :completed|:killed|:failed
;;;;                               [:detail TEXT] [:output TEXT])
;;;;   a producer declaration     (:kind TEXT :label TEXT [:output-limit-bytes N]
;;;;                               [:owner AGENT] :run FN)
;;;;   a producer's hooks         (:cancel FN :done JOB-COMPLETION
;;;;                               [:read-output FN])
;;;;   one snapshot               (:id TEXT :kind TEXT :label TEXT
;;;;                               [:output-limit-bytes N] [:owner-session TEXT]
;;;;                               :status STATUS [:detail TEXT] :started-at N
;;;;                               [:finished-at N] :reported BOOLEAN)
;;;;   one read                   (:text TEXT :snapshot SNAPSHOT)
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The shapes are plists with keyword keys, and the readers name their members
;;;;     `JobOutcome', `JobStart', `JobHooks', `JobSnapshot', and `JobRead' are
;;;;     shapes of plain data.  A plist carries the same shape, so each has a
;;;;     reader here in place of the original's property read.  Keyword keys rather
;;;;     than the wire's camelCase strings, because nothing serializes a job record
;;;;     as JSON in this port; see EIKONAL.HARNESS.NATIVE.SHELL's vocabulary for the convention.
;;;;   `JobStatus' and the outcome union are keyword vocabularies
;;;;     Three string unions upstream become three keyword lists here, so `member'
;;;;     can dispatch and validate by EQL.
;;;;   `JobId' is a string, so the brand is not ported
;;;;     `Branded<\'JobId\'>' is a compile-time phantom type whose runtime
;;;;     counterpart is the same string; a brand is a type-level device with no
;;;;     runtime presence, which `@deepseek-ai/dsh-brand' being recorded as not
;;;;     ported makes explicit.  An id is a plain string here and the registry
;;;;     mints it as `<kind>-N', exactly as the brand's constructor documents.
;;;;   `JobKindMap' is not ported
;;;;     It is a declaration-merge table of producer kinds — `bash', `subagent' —
;;;;     that every value treats as an opaque id namespace.  A Common Lisp kind is
;;;;     the string a producer declares, with no closed registry to extend.
;;;;   A presence member is read by a presence test
;;;;     `job-snapshot-reported' answers NIL for a false report and NIL for an
;;;;     absent member, so a caller that needs to tell them apart asks `(member
;;;;     :reported snapshot)'.  Every optional member uses NIL for `undefined', as
;;;;     this port spells absence everywhere.

(in-package #:eikonal.harness.native.jobs)

;;; ---------------------------------------------------------------------------
;;; Closed vocabularies
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +job-statuses+ '(:running :stopping :completed :killed :failed)
  :test #'equalp
  :documentation "Every task lifecycle state: running, optionally stopping, then exactly one
terminal status.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +terminal-job-statuses+ '(:completed :killed :failed)
  :test #'equalp
  :documentation "The three terminal states, computed once so `member' and the settlement
predicate cannot drift apart.")

(alexandria:define-constant +job-outcome-statuses+ '(:completed :killed :failed)
  :test #'equalp
  :documentation "How a producer may end work: finished, cancelled, or broke.

Member-identical to +TERMINAL-JOB-STATUSES+ by construction — an outcome can only
name a terminal state — but a separate name because the two describe different
things: the three states a record can reach, and the three a producer declares.")

(defun job-status-p (status)
  "Whether STATUS is one of +JOB-STATUSES+."
  (and (member status +job-statuses+) t))

(defun job-terminal-status-p (status)
  "Whether STATUS is one of +TERMINAL-JOB-STATUSES+."
  (and (member status +terminal-job-statuses+) t))

(defun job-outcome-status-p (status)
  "Whether STATUS is one of +JOB-OUTCOME-STATUSES+."
  (and (member status +job-outcome-statuses+) t))

(defun job-kill-result-p (result)
  "Whether RESULT is one of the two answers `kill' gives."
  (and (member result '(:requested :already-finished)) t))

;;; ---------------------------------------------------------------------------
;;; One read-only projection
;;; ---------------------------------------------------------------------------

(defun job-snapshot-id (snapshot)
  "SNAPSHOT's registry-issued id (`<kind>-N')."
  (getf snapshot :id))

(defun job-snapshot-kind (snapshot)
  "The producer kind SNAPSHOT was registered with, which is also its id prefix."
  (getf snapshot :kind))

(defun job-snapshot-label (snapshot)
  "The producer-supplied one-line label."
  (getf snapshot :label))

(defun job-snapshot-output-limit-bytes (snapshot)
  "SNAPSHOT's producer-owned byte cap, or NIL when it declares none."
  (getf snapshot :output-limit-bytes))

(defun job-snapshot-owner-session (snapshot)
  "The session id SNAPSHOT is fenced to, or NIL for an unowned job."
  (getf snapshot :owner-session))

(defun job-snapshot-status (snapshot)
  "SNAPSHOT's current lifecycle state."
  (getf snapshot :status))

(defun job-snapshot-detail (snapshot)
  "SNAPSHOT's kind-specific status detail, or NIL when none was supplied."
  (getf snapshot :detail))

(defun job-snapshot-started-at (snapshot)
  "Epoch milliseconds when SNAPSHOT was registered."
  (getf snapshot :started-at))

(defun job-snapshot-finished-at (snapshot)
  "Epoch milliseconds when SNAPSHOT settled, or NIL while it is live."
  (getf snapshot :finished-at))

(defun job-snapshot-reported (snapshot)
  "Whether a kill, read, wait, or teardown cancel has committed SNAPSHOT's report.

NIL is both a false report and an absent member, so a caller that must tell them
apart asks `(member :reported snapshot)'; no producer in this port omits it."
  (getf snapshot :reported))

;;; ---------------------------------------------------------------------------
;;; One producer declaration
;;; ---------------------------------------------------------------------------

(defun job-start-kind (start)
  "START's producer kind, which is also its id prefix."
  (getf start :kind))

(defun job-start-label (start)
  "START's one-line model-facing label."
  (getf start :label))

(defun job-start-output-limit-bytes (start)
  "START's optional UTF-8 byte cap, or NIL for none."
  (getf start :output-limit-bytes))

(defun job-start-owner (start)
  "The live agent START is owned by, or NIL for an unowned job."
  (getf start :owner))

(defun job-start-tool-call (start)
  "START's creating tool invocation, or NIL.

The shape is `(:tool-call-id CALL-ID :root-call-id ROOT-CALL-ID)'; it is carried
into the durable lifecycle records so a reader can connect a job to the tool call
that started it."
  (getf start :tool-call))

(defun job-start-handle-p (start)
  "Whether START's starter takes the job handle instead of no parameter.

The original always passes the handle; this port keeps the no-parameter shape for
producers declared before the handle existed, and a spec opts in with `:handle t'."
  (and (getf start :handle) t))

(defun job-start-run (start)
  "START's synchronous starter: called once, answering its hooks."
  (getf start :run))

;;; ---------------------------------------------------------------------------
;;; One producer's terminal outcome and control hooks
;;; ---------------------------------------------------------------------------

(defun job-outcome-status (outcome)
  "OUTCOME's terminal status."
  (getf outcome :status))

(defun job-outcome-detail (outcome)
  "OUTCOME's kind-specific detail, or NIL when none was supplied."
  (getf outcome :detail))

(defun job-outcome-output (outcome)
  "OUTCOME's final output for jobs without a read cursor, or NIL."
  (getf outcome :output))

(defun job-hooks-cancel (hooks)
  "HOOKS' termination request: a function of an optional reason."
  (getf hooks :cancel))

(defun job-hooks-done (hooks)
  "HOOKS' completion: the job-completion that settles when the producer releases.
See EIKONAL.HARNESS.NATIVE.JOBS's COMPLETION.LISP for why the original's `Promise<JobOutcome>' is an object
here."
  (getf hooks :done))

(defun job-hooks-update-progress (hooks)
  "HOOKS' live progress-line writer, or NIL for a job that shows no progress."
  (getf hooks :update-progress))

(defun job-hooks-read-output (hooks)
  "HOOKS' incremental output reader, or NIL for a final-output-only job."
  (getf hooks :read-output))

;;; ---------------------------------------------------------------------------
;;; One read
;;; ---------------------------------------------------------------------------

(defun job-read-text (read)
  "The text READ consumed or recovered."
  (getf read :text))

(defun job-read-snapshot (read)
  "READ's snapshot at read time."
  (getf read :snapshot))
