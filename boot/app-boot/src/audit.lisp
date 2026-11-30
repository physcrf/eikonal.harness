;;;; audit.lisp --- startup policy: which inactive entries are fatal
;;;;
;;;; Port of the startup audit from `index.ts`: `formatActivationError`,
;;;; `inactiveEntries`, `failureDetail`, `activationDiagnostic`,
;;;; `inactiveDiagnostic`, `startupDiagnostic`, `auditStartupEntries`, the
;;;; `StartupError` condition, and the `bootstrapIncludes` table.
;;;;
;;;; The Loader settles a tree without rejecting it, so a plugin that never
;;;; activated leaves no trace a host can act on.  This file reads the settled
;;;; tree back and decides: an entry on the global required list -- or the
;;;; bootstrap include itself, because an unreadable root config must be fatal --
;;;; makes the boot fail, and every other inactive entry is a warning that leaves
;;;; its successful siblings running.
;;;;
;;;; Two parts of the original are absent here.
;;;;
;;;; `observeLoaderRejectionCheckpoint` and its rejection map
;;;;   Held an already-diagnosed reason visible across one process rejection
;;;;   checkpoint, so `installFailLoud` could coalesce it with the boot
;;;;   diagnostic.  Neither the checkpoint nor the fail-loud guard exists in this
;;;;   port, so a failed fiber contributes exactly one failure here and there is
;;;;   nothing to retain.
;;;;
;;;; `StartupError`'s non-enumerable `entries` and `startup` fields
;;;;   A CLOS condition has no enumerability, so both are ordinary readers.

(in-package #:eikonal.harness.boot.app-boot)

;;; ---------------------------------------------------------------------------
;;; Conditions
;;; ---------------------------------------------------------------------------

(define-condition boot-error (error)
  ((message :initarg :message :reader boot-error-message)
   (cause :initarg :cause :initform nil :reader boot-error-cause))
  (:documentation
   "A boot failure labelled with the stage it happened in.

CAUSE is whatever signalled underneath, kept so a caller can walk to the original
failure.  The original wraps its cause in a plain `Error`; a condition with a slot
is the same relation with a name.")
  (:report (lambda (condition stream)
             (write-string (boot-error-message condition) stream))))

(define-condition startup-error (boot-error)
  ((entries :initarg :entries :initform '() :reader startup-error-entries)
   (startup :initarg :startup :initform nil :accessor startup-error-startup))
  (:documentation
   "A required entry did not activate, so the boot fails.

ENTRIES is one STARTUP-ENTRY-DIAGNOSTIC per inactive entry, required ones marked.
STARTUP carries the root configuration path and the startup logs BOOT collected,
and is attached after the root fiber is disposed, which is why it is an accessor
rather than a constructor argument."))

;;; ---------------------------------------------------------------------------
;;; What the audit reports
;;; ---------------------------------------------------------------------------

(defstruct (startup-outcome (:constructor make-startup-outcome))
  "Why one entry is not active.

KIND is :FAILED, carrying ERROR and the optional PHASE the failure happened in, or
:PENDING, carrying the MISSING service names.  The original models the two as a
discriminated union; a struct with a kind is the same two shapes and keeps one
list able to hold both."
  (kind :failed :type keyword :read-only t)
  (error nil :read-only t)
  (phase nil :read-only t)
  (missing '() :type list :read-only t))

(defstruct (inactive-entry (:constructor make-inactive-entry))
  "One inactive loader entry with the reason it is inactive.

The ENTRY is retained rather than only its id, because the audit compares entries
by identity across a profile reload and a fresh id would not survive that."
  (entry nil :read-only t)
  (outcome nil :read-only t))

(defstruct (startup-entry-diagnostic (:constructor make-startup-entry-diagnostic))
  "An inactive entry's metadata, without the context or fiber that produced it."
  (id nil :read-only t)
  (module nil :read-only t)
  (required nil :read-only t)
  (fiber-state nil :read-only t)
  (outcome nil :read-only t))

(alexandria:define-constant +required-startup-entry-ids+ '("agent-loop" "webserver" "modules" "connection" "headless-runner" "acp"
    "sdk-jsonrpc-server"
    ;; 0.2.1-rc.3 states the execution form as a composition decision: an enabled
    ;; executor row that fails to activate leaves a deployment that cannot run a
    ;; tool at all, so it is a startup failure rather than a warning.
    "tool-executor-native" "tool-executor-ptc")
  :test #'equalp
  :documentation "Entry ids whose presence defines a usable application.

The list is global rather than profile metadata: a missing or disabled id does not
affect startup, but an enabled listed entry must activate.  It covers shared agent
execution, the application endpoints, the Web bootstrap and transport, and the
tool executor a composition selects.")

(defvar *bootstrap-includes* (make-hash-table :test 'eq)
  "The root include entry MOUNT-ROOT-INCLUDE created, keyed by boot context.

The original uses a WeakMap, which the audit needs so the entry can be recognized
as required without threading it through every call.  A context and the entry it
holds are both referenced by the caller for the life of the boot, so a strong
table holds nothing the caller would have dropped, and it is keyed by EQ because
the question is about one particular context rather than an equal one.")

;;; ---------------------------------------------------------------------------
;;; Rendering a failure
;;; ---------------------------------------------------------------------------

(defun %error-message (value)
  "VALUE's own message.

A condition prints as its report, which is what `princ-to-string` gives it.  A
non-condition is rendered as it stands, which is the original's `String(value)`
for the strings it puts in an outcome directly."
  (princ-to-string value))

(defun %cause-of (condition)
  "The condition CONDITION wraps, or NIL.

Only a BOOT-ERROR carries one.  The original reads the standard `Error.cause`
property, which is set by the same constructors that would set this slot."
  (and (typep condition 'boot-error) (boot-error-cause condition)))

(defun format-activation-error (error)
  "Render ERROR, everything it wraps, and every member of any aggregate it holds.

Each value is reported once: the same condition reachable through two paths -- a
cause and an aggregate membership, which is what a failed plugin produces -- would
otherwise print its whole message twice.  The original prints each error's stack,
which is the part of it a reader can act on; a Common Lisp condition carries no
comparable stack text, so its message stands alone."
  (let ((details '())
        (seen '()))
    (labels ((visit (value)
               (cond
                 ((not (typep value 'condition))
                  (push (%error-message value) details))
                 ((member value seen :test #'eq))
                 (t
                  (push value seen)
                  (push (%error-message value) details)
                  (let ((cause (%cause-of value)))
                    (when cause (visit cause)))
                  (when (typep value 'cordis:aggregate-error)
                    (dolist (member (cordis:aggregate-error-errors value))
                      (visit member)))))))
      (visit error))
    (format nil "~{~a~^~%~}" (nreverse details))))

(defun failure-detail (outcome)
  "Render one failed OUTCOME's activation phase and original error."
  (format nil "~@[~a: ~]~a"
          (startup-outcome-phase outcome)
          (format-activation-error (startup-outcome-error outcome))))

(defun %missing-services-text (missing)
  "MISSING rendered for a diagnostic, or `unknown` when there are none.

The original writes `missing.join(', ') || 'unknown'`, and JavaScript reads the
empty string an empty list joins to as absent.  A Common Lisp string is never
false, so the emptiness has to be tested here: without the test a pending entry
whose services all resolve would report no reason at all."
  (let ((text (format nil "~{~a~^, ~}" missing)))
    (if (string= text "") "unknown" text)))

(defun inactive-diagnostic (failure)
  "Stable per-entry text for reload comparisons and optional warnings."
  (let* ((entry (inactive-entry-entry failure))
         (outcome (inactive-entry-outcome failure))
         (options (cordis-loader:entry-options entry)))
    (format nil "~a (~a): ~a"
            (getf options :id) (getf options :name)
            (if (eq (startup-outcome-kind outcome) :failed)
                (failure-detail outcome)
                (let ((missing (startup-outcome-missing outcome)))
                  (format nil "pending (waiting for ~:[services~;service~]: ~a)"
                          (= (length missing) 1)
                          (%missing-services-text missing)))))))

(defun activation-diagnostic (bin-name failures)
  "Render optional-only failures as one warning, without changing startup policy."
  (format nil "~a: warning: ~d ~:[entries~;entry~] did not activate~%~{~a~^~%~}~%"
          bin-name (length failures) (= (length failures) 1)
          (mapcar #'inactive-diagnostic failures)))

(defun %required-label (entry required)
  "ENTRY's id, marked when it is one of REQUIRED."
  (format nil "~a~:[~; (required)~]"
          (getf (cordis-loader:entry-options entry) :id)
          (not (null (member entry required :test #'eq)))))

(defun startup-diagnostic (bin-name failures required)
  "Group startup failures and pending services, marking every required entry.

The failed plugins come first with their original errors, because that is what a
reader has to act on.  The pending ones follow as a table, ordered required first:
a pending entry is waiting on a service rather than broken, so what matters is
which of them the application cannot start without."
  (let ((lines (list (format nil "~a: startup failed: ~d required ~:[plugins~;plugin~] did not activate"
                             bin-name (length required) (= (length required) 1)))))
    (flet ((emit (&rest more) (setf lines (nconc lines more))))
      (let ((failed (remove-if-not (lambda (failure)
                                     (eq (startup-outcome-kind (inactive-entry-outcome failure))
                                         :failed))
                                   failures))
            (pending (remove-if-not (lambda (failure)
                                      (eq (startup-outcome-kind (inactive-entry-outcome failure))
                                          :pending))
                                    failures)))
        (when failed
          (emit "" (format nil "Failed plugins (~d):" (length failed)))
          (dolist (failure failed)
            (let ((entry (inactive-entry-entry failure))
                  (outcome (inactive-entry-outcome failure)))
              (emit (format nil "  ~a" (%required-label entry required))
                    (format nil "    Package: ~a" (getf (cordis-loader:entry-options entry) :name)))
              (dolist (line (cordis:split-lines (failure-detail outcome)))
                (emit (format nil "    ~a" line))))))
        (when pending
          (setf pending
                (stable-sort pending #'<
                             :key (lambda (failure)
                                    (if (member (inactive-entry-entry failure) required
                                                :test #'eq)
                                        0 1))))
          (let ((width (+ 2 (max 6 (loop for failure in pending
                                         maximize (length (%required-label
                                                           (inactive-entry-entry failure)
                                                           required)))))))
            (emit "" (format nil "Plugins waiting for services (~d):" (length pending))
                  (format nil "  ~vaMissing services" width "Plugin"))
            (dolist (failure pending)
              (let ((missing (startup-outcome-missing (inactive-entry-outcome failure))))
                (emit (format nil "  ~va~a" width
                              (%required-label (inactive-entry-entry failure) required)
                              (%missing-services-text missing)))))))))
    (format nil "~{~a~^~%~}" lines)))

;;; ---------------------------------------------------------------------------
;;; Reading the settled tree
;;; ---------------------------------------------------------------------------

(defun %service-missing-p (ctx name)
  "Return T when NAME does not resolve from CTX.

The lookup signals rather than returning NIL when a plugin context cannot reach a
service, so the probe has to catch that.  A service provided with a NIL value also
reads as missing, which is the collapse NIL already means everywhere else in this
port."
  (handler-case (null (cordis:context-get ctx name))
    (cordis:cannot-get-error () t)))

(defun %entry-inactive-outcome (entry)
  "Why ENTRY is not active, or NIL when it is.

A disabled expression that throws is an entry failure rather than a disabled
entry, so the `:DISABLED` test is inside the same protected form that reads it.
An entry with no fiber never resolved its plugin name, which is what a failed
import leaves behind."
  (let ((disabled (handler-case (cordis-loader:entry-disabled entry)
                    (error (condition)
                      (return-from %entry-inactive-outcome
                        (make-startup-outcome :kind :failed :error condition
                                              :phase "disabled expression failed"))))))
    (when disabled
      (return-from %entry-inactive-outcome nil))
    (let ((fiber (cordis-loader:entry-fiber entry)))
      (unless fiber
        (return-from %entry-inactive-outcome
          (make-startup-outcome :kind :failed :error "failed to import")))
      (case (cordis:fiber-state fiber)
        (:active nil)
        (:failed
         ;; Awaiting recovers the rejection reason the fiber recorded, which is
         ;; the only place a failed plugin's own error survives.
         (handler-case (progn (cordis:fiber-await fiber) nil)
           (error (condition)
             (make-startup-outcome :kind :failed :error condition))))
        (:pending
         (make-startup-outcome
          :kind :pending
          :missing (loop for name being the hash-keys of (cordis:fiber-inject fiber)
                         when (%service-missing-p (cordis:fiber-ctx fiber) name)
                           collect name)))
        (t (make-startup-outcome
            :kind :failed
            :error (format nil "fiber state ~a"
                           (string-downcase (symbol-name (cordis:fiber-state fiber))))))))))

(defun inactive-entries (ctx)
  "Loader entries that are not active, with the reason each one is not.

The tree is read from CTX's loader, so a nested loader's entries are audited with
the tree that holds them."
  (let ((failures '())
        (loader (cordis:context-get ctx 'cordis-loader:loader)))
    (dolist (entry (cordis-loader:entry-tree-entries loader) (nreverse failures))
      (let ((outcome (%entry-inactive-outcome entry)))
        (when outcome
          (push (make-inactive-entry :entry entry :outcome outcome) failures))))))

;;; ---------------------------------------------------------------------------
;;; The audit
;;; ---------------------------------------------------------------------------

(defun audit-startup-entries (ctx bin-name &optional (warn #'%warn-line))
  "Apply startup policy to the settled loader tree of CTX.

An inactive required entry, or an inactive bootstrap include, signals
STARTUP-ERROR whose message covers every inactive entry.  Otherwise every
inactive entry is reported through WARN and the successful siblings keep running.

A required id that is absent from the tree, and a disabled required entry, are
ignored: the policy is about an entry that was meant to activate and did not."
  (let* ((failures (inactive-entries ctx))
         ;; The required set holds entries, not the failure records: STARTUP-DIAGNOSTIC
         ;; and the diagnostics below all ask whether one particular entry is in it,
         ;; which is the original's `Set<Entry>`.
         (required (loop for failure in failures
                         for entry = (inactive-entry-entry failure)
                         when (or (eq entry (gethash ctx *bootstrap-includes*))
                                  (member (getf (cordis-loader:entry-options entry) :id)
                                          +required-startup-entry-ids+
                                          :test #'equal))
                           collect entry)))
    (when required
      (let ((errors (loop for failure in failures
                          for outcome = (inactive-entry-outcome failure)
                          when (eq (startup-outcome-kind outcome) :failed)
                            collect (startup-outcome-error outcome))))
        (error 'startup-error
               :message (startup-diagnostic bin-name failures required)
               :cause (when errors
                        (make-condition 'cordis:aggregate-error
                                        :errors errors
                                        :detail "Plugin activation failures"))
               :entries (mapcar (lambda (failure)
                                  (let* ((entry (inactive-entry-entry failure))
                                         (options (cordis-loader:entry-options entry))
                                         (fiber (cordis-loader:entry-fiber entry)))
                                    (make-startup-entry-diagnostic
                                     :id (getf options :id)
                                     :module (getf options :name)
                                     :required (not (null (member entry required :test #'eq)))
                                     :fiber-state (and fiber (cordis:fiber-state fiber))
                                     :outcome (inactive-entry-outcome failure))))
                                failures))))
    (when failures
      (funcall warn (activation-diagnostic bin-name failures)))
    nil))
