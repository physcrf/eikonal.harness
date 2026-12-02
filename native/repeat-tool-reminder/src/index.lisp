;;;; index.lisp --- the advisory per-agent repeat-call detector
;;;;
;;;; Port of `packages/guard/repeat-tool-reminder/src/index.ts'.  A model that
;;;; hammers the same tool call with the same arguments gets nowhere; this guard
;;;; counts consecutive identical calls per agent and, when the run length hits a
;;;; configured threshold, folds a model-facing reminder onto the post-execute
;;;; decision.  It is advisory: it never vetoes a call and never rewrites one, so
;;;; a later listener can still block or replace the result and the reminder rides
;;;; the outcome either way.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The listeners are registered through CONTEXT-ON
;;;;     `apply(ctx)' calls `ctx.on("tools/post-execute", ...)' and
;;;;     `ctx.on("agent/pre-step", ...)'.  A DEFPLUGIN's body runs with its own
;;;;     context, so HOST:CONTEXT-ON registers each listener as an effect on the
;;;;     plugin's fiber, and disposing that fiber removes both.
;;;;
;;;;   A wildcard pattern is matched directly, not compiled to a RegExp
;;;;     `wildcardToRegExp' escapes every regular-expression metacharacter except
;;;;     `*', then rewrites every `*' to `.*' and anchors the result.  The port has
;;;;     no regular-expression dependency here, and the escapable set is exactly
;;;;     `*'-free, so the language is the same one a glob matcher reads: `*'
;;;;     matches any run of characters and every other character matches itself,
;;;;     over the whole tool name.  %WILDCARD-MATCH is that matcher.
;;;;
;;;;   A parsed-JSON value is the port's JSON model
;;;;     `sortJsonValue' deep-sorts an object's keys and `JSON.stringify' renders
;;;;     the result.  Arguments reach the guard as this port's JSON value — a
;;;;     general vector is an array, a plist is an object, NIL is false, and
;;;;     +EMPTY-OBJECT+ is `{}' — so the deep sort walks that model and the
;;;;     canonical string is JSON-STRINGIFY's.  A JSON object's key order is the
;;;;     plist's, and the sort is by the spelling the writer uses, so two argument
;;;;     objects that differ only in entry order canonicalize identically.
;;;;
;;;;   The per-agent chain table is an EQ weak table
;;;;     `new WeakMap<Agent, Chain>' drops an entry once its agent is unreachable,
;;;;     which is what keeps a disposed agent's chain from being seen by a later
;;;;     one.  A `:TEST #'EQ :WEAKNESS :KEY' hash table is the same value, and this
;;;;     port keys it by the agent object identity the original keyed it by.
;;;;
;;;;   A configuration is a plist with defaults applied at resolution
;;;;     `z.object(...).default(...)' hands `apply' a fully populated config.  The
;;;;     plugin's CONFIG slot is VALIDATE-CONFIG, which resolves the same defaults,
;;;;     so the body reads a resolved plist; APPLY-REPEAT-TOOL-REMINDER still
;;;;     resolves again, as the original's own `validateThresholds' re-checks
;;;;     `thresholds' at `apply' time.

(in-package #:eikonal.harness.native.repeat-tool-reminder)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +plugin-source-name+ "repeat-tool-reminder"
  :test #'equalp
  :documentation "The plugin name stamped on every reminder this guard injects.

The label is load-bearing: an unlabeled context would render as a user prompt in
derived history.  A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +default-thresholds+ #(3 5 8)
  "Consecutive-repeat counts that trigger a reminder, unless configured.")

(alexandria:define-constant +default-arguments-preview-chars+ 500
  :test #'equalp
  :documentation "Maximum characters of canonical arguments quoted in the detailed reminder.")

(alexandria:define-constant +gentle-reminder+ "You are repeating the exact same tool call with identical arguments. Carefully analyze the previous result before calling again: if the task is not complete, try a different approach or different arguments instead of repeating the call."
  :test #'equalp
  :documentation "The gentle first-threshold reminder, keyed to `thresholds[0]' rather than a
literal count, so a custom first threshold keeps the gentle-then-detailed
escalation.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun %key-present-p (plist key)
  "Whether PLIST states KEY, reading keys rather than values so a stated NIL is seen."
  (loop for tail = plist then (cddr tail)
        while (consp tail)
        thereis (eq (car tail) key)))

(defun %plist-entries (config)
  "CONFIG as a proper plist, folding away the two spellings of no configuration.

An absent configuration is NIL here; on the wire an absent one reads as
+EMPTY-OBJECT+, which EIKONAL.HARNESS.UTIL.JSON's keyword model uses for `{}'."
  (cond ((null config) '())
        ((eq config +empty-object+) '())
        ((listp config) config)
        (t (error 'config-list-invalid-error
                  :key "config"
                  :message "repeat-tool-reminder: config must be an object"))))

(defun %string-array (config key)
  "CONFIG's KEY as a general vector of strings, or an empty one when absent.

A list is accepted as well as the wire's array, because an already-resolved
config is re-resolved at apply time."
  (unless (%key-present-p config key)
    (return-from %string-array (vector)))
  (let ((value (getf config key)))
    (unless (or (and (vectorp value) (eq (array-element-type value) t))
                (and (listp value) (not (stringp value))))
      (error (make-config-list-invalid-error key)))
    (let ((items (coerce value 'list)))
      (unless (every #'stringp items)
        (error (make-config-list-invalid-error key)))
      (coerce items 'vector))))

(defun %resolve-thresholds (config)
  "CONFIG's `thresholds' validated and sorted ascending, or the default.

An empty list, an element that is not an integer of at least 2, and a duplicate
are each refused rather than silently falling back.  Sorting here normalizes the
escalation rule, which reads the first element as the gentle tier."
  (if (not (%key-present-p config :thresholds))
      (copy-seq +default-thresholds+)
      (let ((value (getf config :thresholds)))
        (unless (or (and (vectorp value) (eq (array-element-type value) t))
                    (and (listp value) (not (stringp value))))
          (error (make-config-list-invalid-error "thresholds")))
        (let ((items (coerce value 'list)))
          (when (null items)
            (error 'thresholds-empty-error))
          (dolist (item items)
            (unless (and (integerp item) (>= item 2))
              (error (make-threshold-invalid-error item))))
          (when (/= (length items) (length (remove-duplicates items)))
            (error 'thresholds-duplicate-error))
          (coerce (sort (copy-list items) #'<) 'vector)))))

(defun %resolve-arguments-preview-chars (config)
  "CONFIG's `argumentsPreviewChars' validated, or the default."
  (if (not (%key-present-p config :arguments-preview-chars))
      +default-arguments-preview-chars+
      (let ((value (getf config :arguments-preview-chars)))
        (unless (and (integerp value) (>= value 1))
          (error (make-arguments-preview-chars-invalid-error value)))
        value)))

(defun resolve-config (&optional config)
  "Resolve and validate one plugin configuration.

CONFIG is untrusted; an absent one takes every default.  Answers a detached plist
holding the sorted `:thresholds' vector, the `:include' and `:exclude' pattern
vectors, and `:arguments-preview-chars'."
  (let ((entries (%plist-entries config)))
    (list :thresholds (%resolve-thresholds entries)
          :include (%string-array entries :include)
          :exclude (%string-array entries :exclude)
          :arguments-preview-chars (%resolve-arguments-preview-chars entries))))

(defun validate-config (config)
  "Validate CONFIG for the plugin's CONFIG slot.

Answers `(VALUES RESOLVED NIL)' on success, or `(VALUES NIL ISSUES)' with one
`(MESSAGE PATH)' issue when this package's own validation refuses CONFIG — the
shape the configuration seam expects, so the service's config slot accepts it
unchanged."
  (handler-case (values (resolve-config config) nil)
    (repeat-tool-reminder-error (condition)
      (values nil (list (list (princ-to-string condition) nil))))))

;;; ---------------------------------------------------------------------------
;;; Wildcard tracking
;;; ---------------------------------------------------------------------------

(defun %wildcard-match (pattern text)
  "Whether PATTERN matches TEXT wholly, `*' matching any run of characters.

Every other character matches itself, which is the language the original's
escaped RegExp reads.  Backtracking is bounded by the two lengths and only
entered at `*', so the recursion depth is the pattern's length."
  (labels ((attempt (p t-index)
             (cond ((>= p (length pattern)) (= t-index (length text)))
                   ((char= (char pattern p) #\*)
                    (loop for index from t-index to (length text)
                          thereis (attempt (1+ p) index)))
                   ((and (< t-index (length text))
                         (char= (char pattern p) (char text t-index)))
                    (attempt (1+ p) (1+ t-index)))
                   (t nil))))
    (attempt 0 0)))

(defun %compile-patterns (patterns)
  "PATTERNS as matcher functions, in order."
  ;; The inner LET re-binds PATTERN for every closure: LOOP's iteration variable
  ;; is bound once and stepped with SETQ, so closures over it would all read the
  ;; last element and every pattern but the last would go missing.
  (loop for pattern across patterns
        collect (let ((pattern pattern))
                  (lambda (name) (%wildcard-match pattern name)))))

(defun %tracked-p (name include exclude)
  "Whether tool NAME participates in the chain.

An untracked call is transparent: it neither counts nor resets.  A non-empty
INCLUDE restricts tracking to its matches, and an EXCLUDE match removes a name
from tracking regardless."
  (and (or (zerop (length include))
           (some (lambda (matcher) (funcall matcher name)) include))
       (not (some (lambda (matcher) (funcall matcher name)) exclude))))

;;; ---------------------------------------------------------------------------
;;; Canonical arguments
;;; ---------------------------------------------------------------------------

(defun %json-array-p (value)
  "Whether VALUE is a JSON array here: a general vector."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %key-spelling (key)
  "KEY as the object key this port's writer spells it with."
  (if (stringp key) key (string-downcase (symbol-name key))))

(defun %sort-json-value (value)
  "VALUE with every object's entries key-sorted, deeply.

Arrays keep their order; atoms are unchanged.  A plist with an odd trailing
element is written by the writer as an entry holding null, so it is left to the
writer rather than rebuilt here."
  (cond
    ((%json-array-p value)
     (coerce (loop for item across value collect (%sort-json-value item)) 'vector))
    ((consp value)
     (let ((entries '()))
       (loop for (key item) on value by #'cddr
             do (push (cons key (%sort-json-value item)) entries))
       (setf entries
             (stable-sort entries #'string< :key (lambda (entry) (%key-spelling (car entry)))))
       (loop for (key . item) in entries append (list key item))))
    (t value)))

(defun canonicalize (arguments)
  "The canonical string form of one call's ARGUMENTS: deep key-sort, then write."
  (json-stringify (%sort-json-value arguments)))

(defun %preview-arguments (canonical cap)
  "CANONICAL head-truncated to CAP characters, marking how much was omitted.

The cap bounds only the model-visible text; the chain key always uses the full
canonical string."
  (if (<= (length canonical) cap)
      canonical
      (format nil "~a… (+~d more chars)"
              (subseq canonical 0 cap)
              (- (length canonical) cap))))

;;; ---------------------------------------------------------------------------
;;; The reminders
;;; ---------------------------------------------------------------------------

(defun %detailed-reminder (tool-name count canonical-arguments)
  "The detailed later-threshold reminder naming the tool, run length, and arguments."
  (format nil
          "Repeated tool call detected:~%- tool: ~a~%- consecutive_calls: ~d~%- arguments: ~a~%The repeated calls are not making progress. Do not call this tool with these exact arguments again. Inspect the latest result and choose a different action, different arguments, or finish the task if enough evidence has been gathered."
          tool-name count canonical-arguments))

(defun %reminder-message (tool-name count text)
  "One plugin-sourced notice-format user message carrying TEXT."
  (create-user-message
   (vector (list :type :text :text text))
   (list :kind :repeat-tool-reminder :form :notice
         :summary (format nil "~a × ~d" tool-name count))))

;;; ---------------------------------------------------------------------------
;;; The chain
;;; ---------------------------------------------------------------------------

(defun %observe (exec chains thresholds threshold-set include exclude preview-chars)
  "Advance EXEC's agent chain and answer the reminder to deliver, if any.

Counting happens here — in post-execute — because denied calls also flow through
this waterfall, and a model hammering a denied call is exactly the loop worth
breaking.  A direct `tools execute' caller has no model to remind and no id to
key on, so only agent-loop calls participate."
  (let ((agent (execution-agent exec))
        (name (execution-name exec)))
    (unless (or (null agent) (not (%tracked-p name include exclude)))
      (let* ((canonical (canonicalize (execution-arguments exec)))
             (key (json-stringify (vector name canonical)))
             (previous (gethash agent chains))
             (count (if (and previous (equal (car previous) key))
                        (1+ (cdr previous))
                        1)))
        (setf (gethash agent chains) (cons key count))
        (when (nth-value 1 (gethash count threshold-set))
          (%reminder-message
           name count
           (if (= count (aref thresholds 0))
               +gentle-reminder+
               (%detailed-reminder name count
                                   (%preview-arguments canonical preview-chars)))))))))

;;; ---------------------------------------------------------------------------
;;; Folding a reminder onto the downstream decision
;;; ---------------------------------------------------------------------------

(defun %any-user-message-p (messages)
  "Whether MESSAGES holds a user message.

MESSAGES is the pre-step payload's claimed-plus-appended history, which the
agent loop carries as a general vector but a caller may hand a list; either is a
sequence."
  (some (lambda (message)
          (eq (message-source-kind (message-source message)) :user))
        messages))

(defun %prepend-contexts (ours theirs)
  "OURS followed by THEIRS, as a vector, preserving every downstream entry.

THEIRS is the downstream decision's additional contexts, which may be absent,
a list, or a vector; the port's decision plumbing normalizes a vector."
  (coerce (cons ours (coerce (or theirs '()) 'list)) 'vector))

(defun %with-contexts (decision contexts)
  "DECISION with `:ADDITIONAL-CONTEXTS' bound to CONTEXTS, an existing entry dropped."
  (append (loop for (key value) on decision by #'cddr
                unless (eq key :additional-contexts)
                  append (list key value))
          (list :additional-contexts contexts)))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(defun %install (resolved on)
  "Register the two listeners through ON and answer their disposers.

The post-execute listener observes and enriches, never vetoes: it counts first
(state advances regardless of the downstream outcome), delegates so a later
listener can still block or replace, then folds its reminder onto whatever came
back — the reminder rides both decision variants, so a blocked call still gets the
nudge.  The pre-step listener is a pure reset hook: a user interjection changes the
context, and repetition across it is not a loop."
  (let* ((thresholds (getf resolved :thresholds))
        (include (%compile-patterns (getf resolved :include)))
        (exclude (%compile-patterns (getf resolved :exclude)))
        (preview-chars (getf resolved :arguments-preview-chars))
        (threshold-set (let ((table (make-hash-table :test #'eql)))
                         (loop for threshold across thresholds
                               do (setf (gethash threshold table) t))
                         table))
        (chains (make-hash-table :test #'eq :weakness :key)))
    (list
     (funcall on 'tools/post-execute
              (lambda (exec result next)
                (declare (ignore result))
                (let ((reminder (%observe exec chains thresholds threshold-set
                                          include exclude preview-chars)))
                  (let ((downstream (funcall next)))
                    (if (null reminder)
                        downstream
                        (%with-contexts downstream
                                        (%prepend-contexts
                                         reminder
                                         (getf downstream :additional-contexts))))))))
     (funcall on 'agent/pre-step
              (lambda (payload next)
                (let ((agent (getf payload :agent))
                      (messages (getf payload :messages)))
                  (when (%any-user-message-p messages)
                    (remhash agent chains)))
                (funcall next))))))

(define-service repeat-tool-reminder
    (:documentation
     "The advisory repeat-call guard: two listeners over one per-agent chain table.

ON is the host listener capability, so this system uses no container symbol; the
service withdraws both listeners in DEACTIVATE.")
  ((config :initarg :config :initform '() :reader repeat-tool-reminder-config)
   (on :initarg :on :reader repeat-tool-reminder-on)
   (disposers :initform '() :accessor repeat-tool-reminder-disposers)))

(defmethod activate ((service repeat-tool-reminder))
  (setf (repeat-tool-reminder-disposers service)
        (%install (resolve-config (repeat-tool-reminder-config service))
                  (repeat-tool-reminder-on service)))
  service)

(defmethod deactivate ((service repeat-tool-reminder))
  (dolist (dispose (repeat-tool-reminder-disposers service))
    (funcall dispose))
  (setf (repeat-tool-reminder-disposers service) '())
  (values))
