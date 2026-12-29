;;;; index.lisp --- the model-facing job tools, their notice delivery, and policy
;;;;
;;;; Port of `jobs/tool-jobs/src/index.ts'.  Three tools — `job_output',
;;;; `job_list', and `job_kill' — over the `jobs' seam, plus the completion
;;;; delivery every producer relies on: an unreported settlement reaches its
;;;; owning agent, injected into a busy owner's next step or opening a turn on an
;;;; idle one under the default `wakeup' delivery, bounded per owner.
;;;;
;;;; This is the native service form: the job registry, the prompt registry, and
;;;; the tool registry the registration reads are constructor arguments rather
;;;; than context lookups, and the plugin tail is a DEFINE-SERVICE class whose
;;;; ACTIVATE keeps every disposer and whose DEACTIVATE withdraws them in reverse.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The configuration is a keyword-keyed plist and one validator owns it
;;;;     Upstream's `Config' is a schema object and `apply' re-reads it with
;;;;     `??' fallbacks.  Here RESOLVE-TOOL-JOBS-CONFIG is the validation the
;;;;     service's activation runs: the schema states the shape, and the two
;;;;     cross-field refusals `apply' throws are reported as issues in the same
;;;;     channel, so a deployment gets one refusal shape.  Activation resolves
;;;;     once more so a programmatic `register-tool-jobs' with a bare `()' still
;;;;     materializes the schema's defaults.
;;;;   A per-mount table replaces `WeakMap'
;;;;     `outputLimits' and `spentWakes' are `WeakMap's upstream.  A Common Lisp
;;;;     hash table holds its keys strongly, so the entries are created per mount
;;;;     and closed over rather than stored on the execution, and the two-mounts
;;;;     case pins that each mount keeps its own.
;;;;   `statusLine' takes a snapshot here, and the wire form has its own reader
;;;;     The original's one `statusLine' reads a `Pick<JobSnapshot, 'status' |
;;;;     'detail'>'.  A registry snapshot is a keyword-keyed plist and the canonical
;;;;     value's job is a string-keyed wire object, so %WIRE-STATUS-LINE renders the
;;;;     wire form and the exported STATUS-LINE renders the snapshot form.
;;;;   The three tools are the authoring DSL, and their values use string keys
;;;;     `defineTool({...})' becomes DEFINE-TOOL's plist, whose output value must
;;;;     carry string keys because the schema compiler reads them with EQUAL, as
;;;;     EIKONAL.HARNESS.FS.TOOL-FS records.
;;;;   `signal' is carried untouched
;;;;     The original passes `exec.signal' to a bounded wait; here it is the
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL the registry names but does not read, so it
;;;;     rides through with no dependency of this package on that vocabulary.

(in-package #:eikonal.harness.native.tool-jobs)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-jobs-name+ "tool-jobs"
  :test #'equalp
  :documentation "The job controller's diagnostic label.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +tool-jobs-inject+
  (list +tool-runtime-service-name+ +jobs-service-name+ +system-prompt-service-name+)
  "The services the job controls read: the tool registry, the job registry, and
the prompt registry.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.  The native service takes the three instances as
constructor arguments; this constant is the row's dependency spelling.")

(alexandria:define-constant +default-wait-timeout+ 30000
  :test #'equalp
  :documentation "Wait duration applied when `job_output' sets `wait' without `timeout_ms'.")

(alexandria:define-constant +default-max-wait-timeout+ 600000
  :test #'equalp
  :documentation "Hard cap on any single wait, in milliseconds.")

(alexandria:define-constant +default-max-consecutive-wakes+ 3
  :test #'equalp
  :documentation "Turns one owner may have opened by completion wakes before the next notice
degrades to injection, reset by any user-authored input.")

(defparameter +public-job-statuses+ (vector "running" "stopping" "completed" "killed" "failed")
  "Every lifecycle status a public job may report, in enum order.")

(alexandria:define-constant +default-inline-output-bytes+ 2048
  :test #'equalp
  :documentation "Default cap on the unread output a completion notice carries inline.

`0' turns inlining off, which is also what a producer whose own output limit is
smaller than the text achieves: the notice then keeps the collection line.")

(alexandria:define-constant +max-notice-label-chars+ 120
  :test #'equalp
  :documentation "Cap on the label a completion notice repeats, in characters.

The label is caller text — a command line, a task title — and a notice is delivered
whether or not anyone was expecting it, so its first line stands in for the whole.")

(defparameter +max-safe-integer+ (1- (ash 1 53))
  "The largest integer a double-float carries without loss, `Number.MAX_SAFE_INTEGER'.")

;;; ---------------------------------------------------------------------------
;;; The deployment policy
;;; ---------------------------------------------------------------------------

(defconfig tool-jobs-config
  ((wait-timeout-ms
    :type :number :default 30000
    :documentation "The default wait bound in milliseconds.")
   (max-wait-timeout-ms
    :type :number :default 600000
    :documentation "The maximum wait bound in milliseconds.")
   (completion-delivery
    :type (:member :quiet :wakeup) :default :wakeup
    :documentation "How a job completion is delivered: `:quiet' or `:wakeup'.")
   (max-consecutive-wakes
    :type :number :default 3
    :documentation "The maximum consecutive turns a completion may wake.")
   (inline-output-bytes
    :type :number :default 2048
    :documentation "The maximum inline output bytes one result carries.")))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer JavaScript represents exactly."
  (and (integerp value) (<= (- +max-safe-integer+) value +max-safe-integer+)))

(defun resolve-tool-jobs-config (config)
  "Answer `(VALUES RESOLVED NIL)', or `(VALUES NIL ISSUES)', from validated CONFIG.

ISSUES is the list the configuration channel consumes, so the bounds and the two
cross-field refusals `apply' throws upstream reach a deployment the same way.
The defconfig supplies the five defaults and the closed delivery vocabulary."
  (let ((wait-default (tool-jobs-config-wait-timeout-ms config))
        (wait-cap (tool-jobs-config-max-wait-timeout-ms config))
        (delivery (tool-jobs-config-completion-delivery config))
        (budget (tool-jobs-config-max-consecutive-wakes config))
        (inline (tool-jobs-config-inline-output-bytes config)))
    (cond
      ((not (and (realp wait-default) (>= wait-default 1)))
       (values nil
               (list (list (format nil "tool-jobs: waitTimeoutMs (~a) must be at least 1"
                                   wait-default)))))
      ((not (and (realp wait-cap) (>= wait-cap 1)))
       (values nil
               (list (list (format nil "tool-jobs: maxWaitTimeoutMs (~a) must be at least 1"
                                   wait-cap)))))
      ((> wait-default wait-cap)
       (values nil
               (list (list (format nil "tool-jobs: waitTimeoutMs (~a) exceeds maxWaitTimeoutMs (~a)"
                                   wait-default wait-cap)))))
      ;; A budget is a count of turns.  An infinity would leave the runaway chain
      ;; this field exists to bound unbounded, and a fraction never names a turn.
      ((not (and (%safe-integer-p budget) (plusp budget)))
       (values nil
               (list (list (format nil "tool-jobs: maxConsecutiveWakes (~a) must be a whole number of turns"
                                   budget)))))
      ((not (and (%safe-integer-p inline) (not (minusp inline))))
       (values nil
               (list (list (format nil "tool-jobs: inlineOutputBytes (~a) must be a whole number of bytes"
                                   inline)))))
      (t (values (list :wait-timeout-ms wait-default
                       :max-wait-timeout-ms wait-cap
                       :completion-delivery delivery
                       :max-consecutive-wakes budget
                       :inline-output-bytes inline)
                 nil)))))

;;; ---------------------------------------------------------------------------
;;; Reading arguments and rendering status
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in the string-keyed OBJECT, or NIL.  NAME is a wire field name."
  (json-object-field object name))

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.")

(defun %status-line (name detail detail-p)
  "A bracketed status line from NAME and an optional DETAIL.

NAME is a status spelling — a keyword from a snapshot or a string from a wire job
— and is lower-cased the same way either source reads."
  (let ((status (string-downcase (string name))))
    (if detail-p
        (format nil "[status: ~a, ~a]" status detail)
        (format nil "[status: ~a]" status))))

(defun status-line (snapshot)
  "The bracketed status line for registry SNAPSHOT, with producer detail when set."
  (let ((detail (job-snapshot-detail snapshot)))
    (%status-line (job-snapshot-status snapshot) detail (not (null detail)))))

(defun %wire-status-line (job)
  "The bracketed status line for a string-keyed wire JOB."
  (multiple-value-bind (detail present) (json-object-field job "detail")
    (%status-line (%field job "status") detail present)))

(defun %byte-length (text)
  "TEXT's length in UTF-8 octets, the original's `TextEncoder' count."
  (length (sb-ext:string-to-octets text :external-format :utf-8)))

(defun %ends-with-newline-p (text)
  "Whether TEXT ends in a newline, and so needs no added separator."
  (and (plusp (length text)) (char= (char text (1- (length text))) #\Newline)))

(defun %ends-with (text suffix)
  "Whether TEXT ends with SUFFIX."
  (let ((n (length suffix)))
    (and (>= (length text) n)
         (string= text suffix :start1 (- (length text) n)))))

(defun %retain-tail (text max-bytes)
  "The last MAX-BYTES octets of TEXT, trimmed to a UTF-8 boundary."
  (let ((retainer (make-text-retainer (list :kind :tail :max-bytes max-bytes))))
    (text-retainer-push retainer text)
    (retained-text-text (text-retainer-finish retainer))))

(defun %retain-head (text max-bytes)
  "The first MAX-BYTES octets of TEXT, trimmed to a UTF-8 boundary."
  (let ((retainer (make-text-retainer (list :kind :head :max-bytes max-bytes))))
    (text-retainer-push retainer text)
    (retained-text-text (text-retainer-finish retainer))))

(defun fit-with-suffix (content suffix max-bytes omitted)
  "CONTENT plus SUFFIX, tail-retained when it exceeds MAX-BYTES.

OMITTED is the marker the fixed tail reserves when CONTENT already ends with it,
which keeps the marker from doubling."
  (let ((complete (concatenate 'string content suffix)))
    (if (or (null max-bytes) (<= (%byte-length complete) max-bytes))
        complete
        (let* ((fixed (concatenate 'string
                                   (if (%ends-with content (string-left-trim +whitespace+ omitted))
                                       ""
                                       omitted)
                                   suffix))
               (fixed-bytes (%byte-length fixed)))
          (if (>= fixed-bytes max-bytes)
              (%retain-tail fixed max-bytes)
              (concatenate 'string (%retain-tail content (- max-bytes fixed-bytes)) fixed))))))

;;; ---------------------------------------------------------------------------
;;; The public snapshot
;;; ---------------------------------------------------------------------------

(defun %public-job-schema ()
  "The shared schema for job-control outputs, a fresh node each call."
  (list "type" "object" "additionalProperties" nil
        "properties"
        (list "id" (list "type" "string" "required" t)
              "kind" (list "type" "string" "required" t)
              "label" (list "type" "string" "required" t)
              "status" (list "type" "string" "required" t "enum" +public-job-statuses+)
              "detail" (list "type" "string")
              "startedAt" (list "type" "integer" "required" t)
              "finishedAt" (list "type" "integer"))))

(defun %required-job-schema ()
  "The public job schema marked required, the `{ ...PUBLIC_JOB_SCHEMA, required }'
the two object outputs spell."
  (append (%public-job-schema) (list "required" t)))

(defun public-job (snapshot)
  "Remove job ownership and notification bookkeeping from a registry SNAPSHOT.

Answers a string-keyed wire object, which is what the value schema reads."
  (append (list "id" (job-snapshot-id snapshot)
                "kind" (job-snapshot-kind snapshot)
                "label" (job-snapshot-label snapshot)
                "status" (string-downcase (string (job-snapshot-status snapshot))))
          (let ((detail (job-snapshot-detail snapshot)))
            (when detail (list "detail" detail)))
          (list "startedAt" (job-snapshot-started-at snapshot))
          (let ((finished (job-snapshot-finished-at snapshot)))
            (when finished (list "finishedAt" finished)))))

;;; ---------------------------------------------------------------------------
;;; Completion notices
;;; ---------------------------------------------------------------------------

(defparameter +notice-omitted+ (concatenate 'string (string #\Newline) "[notice truncated]")
  "The marker a bounded completion notice reserves." )

(defparameter +notice-action+ (concatenate 'string (string #\Newline) "Done; job_output.")
  "The collection action a bounded completion notice always keeps.")

(defun %notice-label (label)
  "LABEL's first line, capped at +max-notice-label-chars+ characters.

The cap keeps the whole first line rather than appending a cut mark, because a
completion notice is delivered whether or not anyone expected it and its first line
is what a reader scans."
  (let* ((text (or label ""))
         (line (subseq text 0 (or (position #\Newline text) (length text)))))
    (if (> (length line) +max-notice-label-chars+)
        (concatenate 'string (subseq line 0 (1- +max-notice-label-chars+)) "…")
        line)))

(defun %blank-notice-text-p (text)
  "Whether TEXT carries nothing worth inlining."
  (or (null text)
      (string= "" (string-trim '(#\Space #\Tab #\Newline #\Return) text))))

(defun %trim-trailing-lines (text)
  "TEXT without trailing newlines, so the notice does not end in a blank line."
  (string-right-trim (list #\Newline) text))

(defun fit-completion-notice (snapshot &key unread inline-bytes)
  "A completion notice for SNAPSHOT, carrying UNREAD output when it fits.

The job id and the collection action survive every bound; only the kind, label,
and status detail — caller text — are given up first.

INLINE-BYTES caps the notice that carries UNREAD output, and the producer's own
OUTPUT-LIMIT-BYTES caps it further: a producer that declared a small budget is
never handed a notice it never budgeted for.  Answers two values: the text, and
whether it inlined the output — the caller claims the peeked output only in the
latter case, so an output the model did not see stays readable through
`job_output'."
  (let* ((prefix (format nil "background job ~a" (job-snapshot-id snapshot)))
         (detail (format nil " (~a: ~a) finished ~a"
                         (job-snapshot-kind snapshot)
                         (%notice-label (job-snapshot-label snapshot))
                         (status-line snapshot)))
         (sentence (concatenate 'string prefix detail "."))
         (max-bytes (job-snapshot-output-limit-bytes snapshot))
         (body (and (not (%blank-notice-text-p unread))
                    (%trim-trailing-lines unread)))
         (inline-cap (cond ((or (null inline-bytes) (not (plusp inline-bytes))) nil)
                           ((null max-bytes) inline-bytes)
                           (t (min inline-bytes max-bytes))))
         (inline-text (and body
                           (concatenate 'string sentence " Output:"
                                        (string #\Newline) body)))
         (no-output-text (concatenate 'string sentence " No new output.")))
    (cond
      ;; The model reads the output here, so the collection line is redundant.
      ((and inline-text (<= (%byte-length inline-text) inline-cap))
       (values inline-text t))
      ((and (null body) (<= (%byte-length no-output-text) (or max-bytes most-positive-fixnum)))
       (values no-output-text nil))
      (t (values (%collection-notice prefix detail max-bytes) nil)))))

(defun %collection-notice (prefix detail max-bytes)
  "The bounded notice that tells the model to collect output itself.

PREFIX and DETAIL are the unbounded sentence pieces; MAX-BYTES is the producer's
limit, and the job id plus the collection action survive every cut."
  (let ((complete (concatenate 'string prefix detail ". Read its output with job_output.")))
    (if (or (null max-bytes) (<= (%byte-length complete) max-bytes))
        complete
        (let* ((fixed (concatenate 'string prefix +notice-omitted+ +notice-action+))
               (fixed-bytes (%byte-length fixed)))
          (if (<= fixed-bytes max-bytes)
              (if (= fixed-bytes max-bytes)
                  fixed
                  (concatenate 'string
                               prefix
                               (%retain-head detail (- max-bytes fixed-bytes))
                               +notice-omitted+
                               +notice-action+))
              (let* ((compact (concatenate 'string prefix +notice-action+))
                     (compact-bytes (%byte-length compact)))
                (if (<= compact-bytes max-bytes)
                    compact
                    (let ((action-bytes (%byte-length +notice-action+)))
                      (if (>= action-bytes max-bytes)
                          (%retain-tail +notice-action+ max-bytes)
                          (concatenate 'string
                                       (%retain-head prefix (- max-bytes action-bytes))
                                       +notice-action+))))))))))

(defun %peek-job-output (jobs snapshot owner)
  "SNAPSHOT's unread output, without claiming it, or NIL when it cannot be read.

A peek is a best-effort read of a producer's delta: a registry that does not
implement it, or a job that vanished between settlement and this listener, simply
means the notice carries no output."
  (handler-case (progn (job-registry-peek-output jobs (job-snapshot-id snapshot) owner)) (error (condition) (declare (ignore condition)) nil)))

(defun %completion-summary (snapshot)
  "One-line account of a settled SNAPSHOT for the notice form's collapsed row."
  (bound-context-summary
   (format nil "~a ~a ~a"
           (job-snapshot-kind snapshot) (job-snapshot-label snapshot)
           (status-line snapshot))))

;;; ---------------------------------------------------------------------------
;;; The tool-owned content transform
;;; ---------------------------------------------------------------------------

(defun %raw-single-text (content)
  "The text of CONTENT when it is exactly one text block, else NIL."
  (when (and (vectorp content) (= (length content) 1))
    (let ((block (aref content 0)))
      (when (eq :text (content-block-type block))
        (content-block-text block)))))

(defun %bound-single-text (content max-bytes)
  "CONTENT bounded to MAX-BYTES octets when it is a single text block, else NIL."
  (let ((text (%raw-single-text content)))
    (when text
      (vector (list :type :text
                    :text (fit-with-suffix text "" max-bytes
                                           (concatenate 'string (string #\Newline)
                                                        "[result truncated]")))))))

(alexandria:define-constant +steer-poll-interval-ms+ 100
  :test #'equalp
  :documentation "How long one wait slice sleeps before re-checking for a user steer.

A wait ends on settlement, on its deadline, or when a user-authored message is
queued for the current step.  The port has no event to hang that third wake on — the
inbox is projection state, not a channel — so the wait slices its deadline and asks
between slices.  A slice is short enough to feel immediate and long enough that a
long wait does not spin.")

(alexandria:define-constant +terminal-job-statuses+ '(:completed :failed :killed)
  :test #'equalp
  :documentation "The statuses a job never leaves, `job-terminal-status-p' in the local registry.")

(defun %terminal-status-p (status)
  "Whether STATUS is one a job never leaves."
  (and (member status +terminal-job-statuses+ :test #'eq) t))

(defun %now-ms ()
  "The current wall clock in milliseconds."
  (multiple-value-bind (seconds microseconds) (sb-ext:get-time-of-day)
    (+ (* seconds 1000) (floor microseconds 1000))))

(defun %steer-queued-p (agent)
  "Whether AGENT has user-authored input queued for the current step.

Input queued for a LATER turn does not count: a prompt the user scheduled for the
next turn is not a decision to stop waiting now, while a chat steer is."
  (let ((inbox (and agent (handler-case (progn (agent-inbox agent)) (error (condition) (declare (ignore condition)) nil)))))
    (when inbox
      (handler-case (progn (some (lambda (message)
               (eq :user (handler-case (progn (message-source-kind (message-source message))) (error (condition) (declare (ignore condition)) nil))))
             (coerce (inbox-next-step inbox) 'list)))
        (error (condition)
          (declare (ignore condition))
          nil)))))

(defun %visible-output-limit (jobs exec)
  "The output-limit byte cap EXEC should render under, or NIL.

Only the two reading tools carry a cap, and only when the model named a job the
registry still lists."
  (let ((name (execution-name exec)))
    (when (or (equal name "job_output") (equal name "job_kill"))
      (let ((job-id (%field (execution-arguments exec) "job_id")))
        (when (and (stringp job-id) (plusp (length job-id)))
          (loop for snapshot in (job-registry-list jobs (execution-agent exec))
                when (equal (job-snapshot-id snapshot) job-id)
                  return (job-snapshot-output-limit-bytes snapshot)))))))

(defun %finalize-job-content (jobs output-limits exec result)
  "Bound the last-mile content of EXEC to its producer's output limit.

The limit recorded by the pre-execute hook wins over a fresh lookup, and the entry
is consumed.  A `job_output' success keeps its output/status split only while
policy left the default rendering intact."
  (let ((max-bytes (or (gethash exec output-limits)
                       (%visible-output-limit jobs exec))))
    (remhash exec output-limits)
    (when max-bytes
      (when (and (equal (execution-name exec) "job_output")
                 (not (getf result :is-error)))
        ;; The body owns and schema-validates the canonical value.  Preserve its
        ;; output/status split only while policy left the default rendering intact.
        (let* ((value (getf result :value))
               (text (%field value "text"))
               (body (if (plusp (length text)) text "(no new output)"))
               (content (if (%ends-with-newline-p body)
                            (subseq body 0 (1- (length body)))
                            body))
               (suffix (concatenate 'string (string #\Newline)
                                    (%wire-status-line (%field value "job")))))
          (when (equal (%raw-single-text (getf result :content))
                       (concatenate 'string content suffix))
            (return-from %finalize-job-content
              (vector (list :type :text
                            :text (fit-with-suffix content suffix max-bytes
                                                   (concatenate 'string (string #\Newline)
                                                                "[output truncated]"))))))))
      (%bound-single-text (getf result :content) max-bytes))))

;;; ---------------------------------------------------------------------------
;;; The presentation of a pending job control
;;; ---------------------------------------------------------------------------

(defun present-job-call (title kind &optional (raw-input nil raw-input-p))
  "A generic, args-only pending presentation shared by the three job controls.

RAW-INPUT-P keeps a stated empty raw input from collapsing into an absent one."
  (append (list :card :generic :title title :kind kind)
          (when raw-input-p (list :raw-input raw-input))))

(defun validate-job-id (value)
  "The non-empty constraint that ParameterSchemaSpec cannot express."
  (unless (and (stringp value) (plusp (length value)))
    (error 'invalid-job-id-error
           :message (format nil "invalid job_id: expected a non-empty string, got ~s" value)))
  value)

;;; ---------------------------------------------------------------------------
;;; The three tools
;;; ---------------------------------------------------------------------------

(defparameter +job-output-description+
  (concatenate 'string
               "Read a background job. Stream jobs return only output since the previous read; "
               "final-output jobs return their result after settlement. Every response ends with "
               "`[status: ...]`. Reads are non-blocking unless `wait: true`, which waits up to the configured cap.")
  "The `job_output' description, verbatim.")

(alexandria:define-constant +job-list-description+ "List your background jobs (running and finished) with their ids, kinds, and statuses."
  :test #'equalp
  :documentation "The `job_list' description, verbatim.")

(defparameter +job-kill-description+
  (concatenate 'string
               "Request cancellation of a running background job by job id. Returns immediately; the job "
               "settles as killed once its work actually stops.")
  "The `job_kill' description, verbatim.")

(defun %job-output-tool (jobs config output-limits)
  "Build the registry-ready `job_output' tool bound to the deployment."
  (let ((wait-default (getf config :wait-timeout-ms))
        (wait-cap (getf config :max-wait-timeout-ms)))
    (define-tool
     (list
      :name "job_output" :safety :read
      :description +job-output-description+
      :parameters
      (list "job_id"
            (list "type" "string" "required" t
                  "description" "Job id returned by the tool that started the background work.")
            "wait"
            (list "type" "boolean"
                  "description" "Block until the job reaches a terminal status or the timeout expires. A timed-out wait returns [status: running] and leaves the job alive.")
            "timeout_ms"
            (list "type" "number"
                  "description" "Max wait in milliseconds (only meaningful with wait: true). Defaults to the configured wait timeout; capped by the configured maximum."))
      :finalize-content
      (lambda (exec result) (%finalize-job-content jobs output-limits exec result))
      :output
      (list :schema
            (list "type" "object" "additionalProperties" nil
                  "properties"
                  (list "text" (list "type" "string" "required" t)
                        "job" (%required-job-schema)
                        ;; A wait that yielded to a user steer says so, so the
                        ;; model knows the job is still running on purpose.
                        "steered" (list "type" "boolean")))
            :render
            (lambda (args value)
              (declare (ignore args))
              (let* ((native (%field value "text"))
                     (body (if (plusp (length native)) native "(no new output)"))
                     (separator (if (%ends-with-newline-p body) "" (string #\Newline)))
                     (status (if (%field value "steered")
                                 (format nil "[status: ~a, user steered]"
                                         (%field (%field value "job") "status"))
                                 (%wire-status-line (%field value "job")))))
                (vector (list :type :text
                              :text (concatenate 'string body separator status))))))
      :execute
      (lambda (args exec)
        (let* ((id (validate-job-id (%field args "job_id")))
               (agent (execution-agent exec))
               (steered nil))
          (when (eq t (%field args "wait"))
            (let* ((timeout (min (or (%field args "timeout_ms") wait-default) wait-cap))
                   (deadline (+ (%now-ms) timeout)))
              (loop
                (let* ((remaining (- deadline (%now-ms)))
                       (slice (max 1 (min +steer-poll-interval-ms+ remaining)))
                       (snapshot (job-registry-wait jobs id slice agent
                                                    (execution-signal exec))))
                  (cond
                    ((%terminal-status-p (job-snapshot-status snapshot))
                     (return))
                    ;; A chat steer outranks the wait: the user is typing, so hand
                    ;; the turn back with the job still running.
                    ((%steer-queued-p agent)
                     (setf steered t)
                     (return))
                    ((<= remaining 0) (return)))))))
          (let ((read (job-registry-read jobs id agent)))
            (append (list "text" (job-read-text read)
                          "job" (public-job (job-read-snapshot read)))
                    (when steered (list "steered" t))))))
      :present-call
      (lambda (args)
        (present-job-call
         (format nil "Read output from background job ~a" (%field args "job_id"))
         :read (%field args "job_id")))))))

(defun %job-list-tool (jobs)
  "Build the registry-ready `job_list' tool bound to the deployment."
  (define-tool
    (list :name "job_list" :safety :read
          :description +job-list-description+
          :parameters +empty-object+
          :output
          (list :schema (list "type" "array" "items" (%public-job-schema))
                :render
                (lambda (args value)
                  (declare (ignore args))
                  (vector (list :type :text
                                :text (if (zerop (length value))
                                          "(no background jobs)"
                                          (format nil "~{~a~^~%~}"
                                                  (loop for job across value
                                                        collect (format nil "~a [~a] ~a — ~a"
                                                                        (%field job "id")
                                                                        (%field job "kind")
                                                                        (%field job "status")
                                                                        (%field job "label")))))))))
          :execute
          (lambda (args exec)
            (declare (ignore args))
            (coerce (loop for snapshot in (job-registry-list jobs (execution-agent exec))
                          collect (public-job snapshot))
                    'vector))
          :present-call
          (lambda (args)
            (declare (ignore args))
            (present-job-call "List background jobs" :read)))))

(defun %job-kill-tool (jobs output-limits)
  "Build the registry-ready `job_kill' tool bound to the deployment."
  (define-tool
    (list :name "job_kill" :safety :execute
          :description +job-kill-description+
          :parameters
          (list "job_id"
                (list "type" "string" "required" t
                      "description" "Job id returned by the tool that started the background work.")
                "reason"
                (list "type" "string"
                      "description" "Optional short reason, recorded in the log and forwarded to the job."))
          :finalize-content
          (lambda (exec result) (%finalize-job-content jobs output-limits exec result))
          :output
          (list :schema
                (list "type" "object" "additionalProperties" nil
                      "properties"
                      (list "outcome" (list "type" "string" "required" t
                                            "enum" (vector "cancellation-requested" "already-finished"))
                            "job" (%required-job-schema)))
                :render
                (lambda (args value)
                  (declare (ignore args))
                  (let ((job (%field value "job")))
                    (vector (list :type :text
                                  :text (if (equal (%field value "outcome") "already-finished")
                                            (format nil "job ~a had already finished ~a"
                                                    (%field job "id") (%wire-status-line job))
                                            (format nil "requested cancellation of job ~a"
                                                    (%field job "id"))))))))
          :execute
          (lambda (args exec)
            (let* ((id (validate-job-id (%field args "job_id")))
                   (result (job-registry-kill jobs id (execution-agent exec) (%field args "reason")))
                   ;; A snapshot describes current state without consuming pending output.
                   (snapshot (public-job (job-registry-get jobs id (execution-agent exec)))))
              (list "outcome" (if (eq result :already-finished)
                                  "already-finished"
                                  "cancellation-requested")
                    "job" snapshot)))
          :present-call
          (lambda (args)
            (present-job-call
             (format nil "Kill background job ~a" (%field args "job_id"))
             :execute (%field args "job_id"))))))

;;; ---------------------------------------------------------------------------
;;; The prompt section
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-jobs-section+ "Track every background job id you start. You are notified in-session when a job finishes — do not busy-poll or sleep on one; keep working on independent steps and do not duplicate a running job's work. Before giving a final answer, collect every still-relevant job with job_output (set wait: true only when you are genuinely blocked on it), and job_kill jobs that stopped mattering."
  :test #'equalp
  :documentation "Cross-call guidance that belongs in the prompt rather than one call's schema prose.")

;;; ---------------------------------------------------------------------------
;;; Delivery-lane decision
;;; ---------------------------------------------------------------------------

(defun %owner-turn-open-p (owner)
  "Whether OWNER's session still holds a turn that never reached `turn/end'.

AGENT-STATUS alone is not enough to pick the lane.  On 2026-10-23 an eikonal
session showed a completion notice taking the wake lane while the owner's turn
was still mid-step: the notice opened a second turn on the same session, the
first one never wrote `turn/end', and the editor's chat panel reported a turn
that \"did not finish\".  The durable boundary is the fact that survives that
window — a `turn/start' with no later `turn/end' means a turn is open, whatever
the phase says — so the notice has to be injected into that turn's next step
instead of opening another one.

Only consulted after AGENT-STATUS answered `:idle', so the scan runs at most once
per settlement on an idle owner.  A session that cannot be read answers `nil':
the caller then keeps the status-based lane, which is the pre-existing behavior."
  (handler-case (progn (let* ((session (agent-session owner))
           (events (session-events session 0 nil :decode t))
           (last-start -1)
           (last-end -1))
      (loop for index from 0 below (length events)
            for type = (event-type (aref events index))
            do (cond ((eq type :turn/start) (setf last-start index))
                     ((eq type :turn/end) (setf last-end index))))
      (> last-start last-end)))
    (error (condition)
      (declare (ignore condition))
      nil)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-tool-jobs (ctx services config)
  "Register the job controller, the tools, their prompt section, and delivery.

CTX is the registration context; SERVICES is the plist of the job registry, the
prompt registry, and the tool registry instances the controls and listeners read,
so the composition wires them instead of the controls looking dependencies up.
Answers the disposers, in registration order, that withdraw everything this call
started.

The configuration is resolved first, so a deployment with an unusable wait bound
or wake budget registers nothing at all."
  (dolist (key '(:jobs :prompts :tools))
    (unless (getf services key)
      (error "tool-jobs: the ~a service was not supplied" key)))
  (multiple-value-bind (resolved issues) (resolve-tool-jobs-config config)
    (when issues
      (error 'validation-error :issues issues))
    (let* ((jobs (getf services :jobs))
           (prompts (getf services :prompts))
           (tools (getf services :tools))
           (delivery (getf resolved :completion-delivery))
           (wake-budget (getf resolved :max-consecutive-wakes))
           ;; Turns this service opened on each owner since that owner last
           ;; consumed human input; a same-session replacement starts fresh.
           (spent-wakes (make-hash-table :test 'eq))
           ;; One execution's recorded limit, consumed by its finalizer.
           (output-limits (make-hash-table :test 'eq))
           (disposers '()))
      (flet ((remember (disposer) (push disposer disposers)))
        ;; Nothing spends the budget under quiet delivery, so nothing refills it.
        (when (eq delivery :wakeup)
          (remember
           (host:context-on
            ctx 'agent/inbox/claimed
            (lambda (payload)
              ;; Claiming is the point the human's input actually enters a step; a
              ;; notice this service itself queued must not refill the budget it spent.
              (when (eq :user (message-source-kind (message-source (getf payload :message))))
                (remhash (getf payload :agent) spent-wakes))
              nil))))
        (remember
         (host:context-on
          ctx 'tools/pre-execute
          (lambda (exec next)
            (let ((max-bytes (%visible-output-limit jobs exec)))
              (when max-bytes (setf (gethash exec output-limits) max-bytes)))
            (funcall next))
          :prepend t))
        ;; Producers may start work only while a controller is attached.
        (remember (job-registry-attach-controller jobs ctx +tool-jobs-name+))
        ;; Cross-call guidance follows the filesystem sections and precedes product
        ;; sections.
        (remember
         (system-prompt-section
          prompts ctx
          (list :name "tool:jobs"
                :order (system-prompt-get-section-order prompts :tool-jobs)
                :text +tool-jobs-section+)))
        ;; Use the exact lifecycle owner; reusable ids could resolve to a
        ;; replacement.  A busy owner is injected, an idle owner woken, and the
        ;; registry routes each settlement to the listeners its owner's scope chain
        ;; reaches.  \"Busy\" includes an owner whose phase reads idle while its
        ;; session still holds an open turn: opening a turn there is what strands
        ;; the earlier one (see %OWNER-TURN-OPEN-P).
        (remember
         (job-registry-on-job-done
          jobs ctx
          (lambda (snapshot owner)
            (unless (or (job-snapshot-reported snapshot) (null owner))
              ;; Peek before deciding: the notice inlines the unread output when it
              ;; fits, and claims it only then.  Output it did not inline stays on the
              ;; job, so a later `job_output' still reports it.
              (multiple-value-bind (notice inlined-p)
                  (fit-completion-notice
                   snapshot
                   :unread (%peek-job-output jobs snapshot owner)
                   :inline-bytes (getf resolved :inline-output-bytes))
                (when inlined-p
                  (handler-case (progn (job-registry-claim-peeked-output jobs (job-snapshot-id snapshot) owner)) (error (condition) (declare (ignore condition)) nil)))
                (let ((message
                        (create-user-message
                         (vector (list :type :text :text notice))
                         (list :kind :tool-jobs :form :notice
                               :summary (%completion-summary snapshot)))))
                (let ((spent (or (gethash owner spent-wakes) 0)))
                  (if (and (eq delivery :wakeup)
                           (eq :idle (agent-status owner))
                           (not (%owner-turn-open-p owner))
                           (< spent wake-budget))
                      (progn
                        (setf (gethash owner spent-wakes) (1+ spent))
                        (agent-followup owner message))
                      (agent-inject owner message))))))
            nil)))
        (remember (tool-runtime-register tools ctx (%job-output-tool jobs resolved output-limits)))
        (remember (tool-runtime-register tools ctx (%job-list-tool jobs)))
        (remember (tool-runtime-register tools ctx (%job-kill-tool jobs output-limits))))
      (nreverse disposers))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-jobs-service
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.jobs:+jobs-service-name+
           eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The model-facing background-job tools, their prompt section, and delivery.

CONTEXT is the registration context; SERVICES is the plist of the job registry,
prompt registry, and tool registry instances the controls and listeners read, so
the composition wires them instead of the service looking dependencies up.
ACTIVATE resolves the configuration and keeps every registration's disposer;
DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader tool-jobs-service-context)
   (services :initarg :services :reader tool-jobs-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-jobs-service-configuration)))

(defmethod activate ((service tool-jobs-service))
  "Register the job controls, their prompt section, and completion delivery.

The configuration is resolved first, so a deployment with an unusable wait bound
or wake budget registers nothing at all."
  (service-add-disposers
   service
   (register-tool-jobs (tool-jobs-service-context service)
                       (tool-jobs-service-services service)
                       (tool-jobs-service-configuration service)))
  service)
