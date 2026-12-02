;;;; diagnostics.lisp --- why an entry is not active
;;;;
;;;; The native loader settles a tree without rejecting it, so a row that never
;;;; mounted leaves no exception behind for a launcher to catch.  This file reads
;;;; the settled tree back and names the two states that matter:
;;;
;;;;   :FAILED   the row or its activation signalled; the condition is kept
;;;;   :PENDING  the row is waiting for services its :INJECT names
;;;
;;;; A :DISABLED row is not inactive: it was switched off on purpose, exactly as
;;;; the Cordis boot treats it.  AUDIT-STARTUP-ENTRIES is the policy on top:
;;;; an inactive required id fails the start, every other inactive row is a
;;;; warning that leaves its siblings running.

(in-package #:eikonal.harness.native.host)

;;; ---------------------------------------------------------------------------
;;; What the audit reports
;;; ---------------------------------------------------------------------------

(defstruct (startup-outcome (:constructor make-startup-outcome
                                         (&key (kind :failed) error phase missing)))
  "Why one entry is not active.

KIND is :FAILED, carrying ERROR and the optional PHASE the failure happened in,
or :PENDING, carrying the MISSING service names (and optionally a PHASE saying
why the entry was never attempted)."
  (kind :failed :read-only t)
  (error nil :read-only t)
  (phase nil :read-only t)
  (missing '() :type list :read-only t))

(defstruct (inactive-entry (:constructor make-inactive-entry (&key entry outcome)))
  "One inactive entry and the reason it is inactive."
  (entry nil :read-only t)
  (outcome nil :read-only t))

(defstruct (startup-entry-diagnostic (:constructor make-startup-entry-diagnostic
                                                   (&key id module required
                                                         fiber-state outcome)))
  "An inactive entry's metadata, without the context or fiber behind it."
  (id nil :read-only t)
  (module nil :read-only t)
  (required nil :read-only t)
  (fiber-state nil :read-only t)
  (outcome nil :read-only t))

(defparameter +required-startup-entry-ids+ '("agent-loop" "webserver" "modules" "connection" "headless-runner" "acp"
    "sdk-jsonrpc-server"
    "tool-executor-native" "tool-executor-ptc")
  "Entry ids whose presence defines a usable application.

The list is the Cordis boot's startup policy; a host that wants a narrower or
wider policy passes :REQUIRED to AUDIT-STARTUP-ENTRIES.  A missing or disabled
id does not affect startup, but an enabled listed entry must activate.")

(defun entry-outcome (entry)
  "The STARTUP-OUTCOME of ENTRY, or NIL when it is active or disabled."
  (case (entry-state entry)
    (:failed
     (make-startup-outcome :kind :failed
                           :error (entry-error entry)
                           :phase (entry-phase entry)))
    (:pending
     (make-startup-outcome :kind :pending
                           :missing (entry-missing entry)
                           :phase (entry-phase entry)))
    (otherwise nil)))

(defun %thing-tree (thing)
  (cond
    ((host-tree-p thing) thing)
    ((host-context-p thing)
     (or (context-tree thing)
         (error 'host-error :message "the context has no mounted tree")))
    (t (error 'host-error
              :message (format nil "~s is neither a host tree nor a context" thing)))))

(defun %thing-host (thing)
  (if (host-tree-p thing) (tree-host thing) thing))

(defun inactive-entries (thing)
  "Every entry of THING that is neither active nor disabled, with its reason.

THING is a HOST-TREE or the host context it was mounted into."
  (let ((failures '()))
    (dolist (entry (tree-entries (%thing-tree thing))
                   (nreverse failures))
      (let ((outcome (entry-outcome entry)))
        (when outcome
          (push (make-inactive-entry :entry entry :outcome outcome) failures))))))

;;; ---------------------------------------------------------------------------
;;; Rendering a failure
;;; ---------------------------------------------------------------------------

(defun %missing-services-text (missing)
  (let ((text (format nil "~{~a~^, ~}" (mapcar (lambda (name)
                                                 (if (stringp name)
                                                     name
                                                     (prin1-to-string name)))
                                               missing))))
    (if (string= text "") "unknown" text)))

(defun failure-detail (outcome)
  "Render a failed OUTCOME's phase and original error."
  (format nil "~@[~a: ~]~a"
          (startup-outcome-phase outcome)
          (princ-to-string (startup-outcome-error outcome))))

(defun inactive-diagnostic (failure)
  "Stable per-entry text for a reload comparison or an optional warning."
  (let* ((entry (inactive-entry-entry failure))
         (outcome (inactive-entry-outcome failure)))
    (format nil "~a (~a): ~a"
            (entry-id entry)
            (let ((name (entry-name entry)))
              (if (stringp name) name (prin1-to-string name)))
            (if (eq (startup-outcome-kind outcome) :failed)
                (format nil "failed: ~a" (failure-detail outcome))
                (format nil "pending (waiting for ~:[services~;service~]: ~a)~@[ (~a)~]"
                        (= (length (startup-outcome-missing outcome)) 1)
                        (%missing-services-text (startup-outcome-missing outcome))
                        (startup-outcome-phase outcome))))))

(defun activation-diagnostic (bin-name failures)
  "Render optional-only failures as one warning, without changing policy."
  (format nil "~a: warning: ~d ~:[entries~;entry~] did not activate~%~{~a~^~%~}~%"
          bin-name (length failures) (= (length failures) 1)
          (mapcar #'inactive-diagnostic failures)))

(defun %required-label (entry required)
  (format nil "~a~:[~; (required)~]"
          (entry-id entry)
          (not (null (member entry required :test #'eq)))))

(defun startup-diagnostic (bin-name failures required)
  "Group startup failures and pending services, marking every required entry."
  (let ((lines (list (format nil "~a: startup failed: ~d required ~:[plugins~;plugin~] did not activate"
                             bin-name (length required) (= (length required) 1)))))
    (flet ((emit (&rest more) (setf lines (nconc lines more))))
      (let ((failed (remove-if-not
                     (lambda (failure)
                       (eq (startup-outcome-kind (inactive-entry-outcome failure))
                           :failed))
                     failures))
            (pending (remove-if-not
                      (lambda (failure)
                        (eq (startup-outcome-kind (inactive-entry-outcome failure))
                            :pending))
                      failures)))
        (when failed
          (emit "" (format nil "Failed entries (~d):" (length failed)))
          (dolist (failure failed)
            (let ((entry (inactive-entry-entry failure))
                  (outcome (inactive-entry-outcome failure)))
              (emit (format nil "  ~a" (%required-label entry required))
                    (format nil "    Name: ~a" (entry-name entry)))
              (dolist (line (uiop:split-string (failure-detail outcome)
                                               :separator '(#\Newline)))
                (emit (format nil "    ~a" line))))))
        (when pending
          (setf pending
                (stable-sort pending #'<
                             :key (lambda (failure)
                                    (if (member (inactive-entry-entry failure)
                                                required :test #'eq)
                                        0 1))))
          (let ((width (+ 2 (max 6 (loop for failure in pending
                                         maximize (length (%required-label
                                                           (inactive-entry-entry failure)
                                                           required)))))))
            (emit "" (format nil "Entries waiting for services (~d):" (length pending))
                  (format nil "  ~vaMissing services" width "Entry"))
            (dolist (failure pending)
              (let ((missing (startup-outcome-missing
                              (inactive-entry-outcome failure))))
                (emit (format nil "  ~va~a" width
                              (%required-label (inactive-entry-entry failure) required)
                              (%missing-services-text missing)))))))))
    (format nil "~{~a~^~%~}" lines)))

;;; ---------------------------------------------------------------------------
;;; The audit
;;; ---------------------------------------------------------------------------

(defun %entry-diagnostic (failure required)
  (let* ((entry (inactive-entry-entry failure))
         (fiber (entry-fiber entry)))
    (make-startup-entry-diagnostic
     :id (entry-id entry)
     :module (entry-name entry)
     :required (not (null (member entry required :test #'eq)))
     :fiber-state (and fiber (fiber-state fiber))
     :outcome (inactive-entry-outcome failure))))

(defun audit-startup-entries (thing bin-name &key required (warn nil))
  "Apply startup policy to THING, a mounted tree or its host context.

An inactive entry whose id is in REQUIRED (default NONE) signals STARTUP-ERROR
whose message covers every inactive entry; every other inactive entry is
reported through WARN, a function of one string, and the successful siblings keep
running.  Answers the list of inactive entries.

A required id that is absent, or a disabled one, is ignored: the policy is about
an entry that was meant to activate and did not."
  (let* ((failures (inactive-entries thing))
         (required (or required '()))
         (required-entries
           (loop for failure in failures
                 for entry = (inactive-entry-entry failure)
                 when (member (entry-id entry) required :test #'equal)
                   collect entry)))
    (when required-entries
      (let ((errors (loop for failure in failures
                          for outcome = (inactive-entry-outcome failure)
                          when (eq (startup-outcome-kind outcome) :failed)
                            collect (startup-outcome-error outcome))))
        (error 'startup-error
               :message (startup-diagnostic bin-name failures required-entries)
               :cause (when errors
                        (make-condition 'aggregate-error
                                        :errors errors
                                        :detail "entry activation failures"))
               :entries (mapcar (lambda (failure)
                                  (%entry-diagnostic failure required-entries))
                                failures))))
    (when failures
      (let ((text (activation-diagnostic bin-name failures)))
        (if warn
            (funcall warn text)
            (logger-warn (context-logger (%thing-host thing)) "~a" text))))
    failures))
