;;;; process.lisp --- the background process handle and its settlement
;;;;
;;;; Copied from `shell/bash-local/src/process.lisp', because the native executor
;;;; carries the local spawn mechanics itself.  The original object literal
;;;; `startArgv' builds upstream — its `done' continuation, its consuming
;;;; `readOutput', and its `kill' — is the same handle here; the three
;;;; closure-captured offsets and the once-only provider-failure note are slots of a
;;;; class.
;;;;
;;;; Three differences from the copied file:
;;;;
;;;;   A promise continuation is a settling thread
;;;;     `running.done.then(onOutcome, onError)' stamps the handle's facts the
;;;;     moment the process settles, whether or not anyone awaits it.  A blocking
;;;;     SHELL-PROCESS-DONE cannot do that — a caller that never asks would never
;;;;     see the settle — so the stamping runs on a thread that waits on
;;;;     SUBPROCESS-HANDLE-DONE, and SHELL-PROCESS-DONE joins it.
;;;;   The settlement hook belongs to this module
;;;;     The source's hook was BASH-LOCAL-ON-PROCESS-DONE, which the
;;;;     sandbox-consuming subclass overrode.  A native service may not inherit that
;;;;     class, so the hook is BASH-SANDBOX-ON-PROCESS-DONE here, defined in this
;;;;     file with an empty base method and overridden by INDEX.LISP's executor.
;;;;   The process is a class, not a closure
;;;;     The offsets, the note, and the handle are slots, and the three members are
;;;;     methods on the class, because a Common Lisp closure has no place to hang
;;;;     them.

(in-package #:eikonal.harness.native.bash-sandbox)

;;; ---------------------------------------------------------------------------
;;; The handle
;;; ---------------------------------------------------------------------------

(defclass bash-sandbox-process (shell-process)
  ((executor :initarg :executor :reader bash-sandbox-process-executor)
   (handle :initarg :handle :reader bash-sandbox-process-handle)
   (spec :initarg :spec :reader bash-sandbox-process-spec)
   (stdout-reader :initarg :stdout-reader :reader bash-sandbox-process-stdout-reader)
   (stderr-reader :initarg :stderr-reader :reader bash-sandbox-process-stderr-reader)
   (stdout-offset :initform 0 :accessor bash-sandbox-process-stdout-offset)
   (stderr-offset :initform 0 :accessor bash-sandbox-process-stderr-offset)
   (provider-failure-note :initform nil
                          :accessor bash-sandbox-process-provider-failure-note)
   (thread :initform nil :accessor bash-sandbox-process-thread))
  (:documentation
   "One background process the sandbox executor owns.

HANDLE is the subprocess seam's live handle, SPEC the resolved spec the process is
owned under, and the two READER slots the collect-mode streams the executor
requested.  The offsets are whole-stream coordinates into those readers, so
consecutive reads never re-deliver."))

;;; ---------------------------------------------------------------------------
;;; The settlement hook
;;; ---------------------------------------------------------------------------

(defgeneric bash-sandbox-on-process-done
    (executor process stderr provider-rejected provider-error)
  (:documentation
   "Settlement hook for the executor that attaches sandbox facts to PROCESS.

Called after exit facts or provider-failure output are stamped and before
SHELL-PROCESS-DONE answers.  STDERR is the process's retained stderr tail, the
provider-failure note on the rejection path; PROVIDER-REJECTED says whether the
subprocess provider refused without a direct outcome, and PROVIDER-ERROR is that
rejection, which may be NIL.  The base implementation is intentionally empty.")
  (:method ((executor service) process stderr provider-rejected provider-error)
    (declare (ignore executor process stderr provider-rejected provider-error))
    nil))

;;; ---------------------------------------------------------------------------
;;; Construction and settlement
;;; ---------------------------------------------------------------------------

(defun %settle-bash-sandbox-process (process)
  "Stamp PROCESS's facts once its handle settles, and report a rejection.

The original's two `done' continuations.  Runs on its own thread, so a caller that
never asks for SHELL-PROCESS-DONE still observes the settle."
  (let* ((executor (bash-sandbox-process-executor process))
         (handle (bash-sandbox-process-handle process))
         (spec (bash-sandbox-process-spec process))
         (signal (shell-exec-spec-signal spec)))
    (handler-case
        (let ((outcome (subprocess-handle-done handle)))
          ;; Wait for the managed range to drain, so a read after settlement sees
          ;; every byte the collectors had in flight — the same step the provider's
          ;; own release thread takes.
          (handler-case (subprocess-handle-wait-for-exit handle)
            (error () nil))
          (when (eq (shell-process-status process) :running)
            (setf (shell-process-status process)
                  (if (or (and signal (abort-signal-aborted-p signal))
                          (getf outcome :signal))
                      :killed
                      :completed)))
          (setf (shell-process-exit-code process) (getf outcome :exit-code)
                (shell-process-signal process) (getf outcome :signal))
          (bash-sandbox-on-process-done
           executor process
           (getf (subprocess-output-reader-read-from
                  (bash-sandbox-process-stderr-reader process) 0)
                 :text)
           nil nil))
      (error (condition)
        ;; A provider rejection has no public stage, so a neutral note is delivered
        ;; once through the read path.
        (setf (shell-process-status process) :killed)
        (let ((note (format nil "subprocess failed before reporting an outcome: ~a"
                            (handler-case (princ-to-string condition)
                              (error () "unprintable provider failure")))))
          (setf (bash-sandbox-process-provider-failure-note process) note)
          (bash-sandbox-on-process-done executor process note t condition))))))

(defun make-bash-sandbox-process (executor spec handle)
  "Build the live handle for HANDLE, and start its settling thread.

Signals DROPPED-COLLECT-STREAM-ERROR when the provider answered without the
collect readers this executor requested."
  (let ((collected (subprocess-handle-collected handle)))
    (let ((stdout (subprocess-collected-stdout collected))
          (stderr (subprocess-collected-stderr collected)))
      (unless (and stdout stderr)
        (error 'dropped-collect-stream-error))
      (let ((process (make-instance 'bash-sandbox-process
                                    :executor executor
                                    :spec spec
                                    :handle handle
                                    :stdout-reader stdout
                                    :stderr-reader stderr
                                    :status :running
                                    :exit-code nil
                                    :signal nil)))
        (setf (bash-sandbox-process-thread process)
              (eikonal.harness.threads:make-thread
               (lambda () (%settle-bash-sandbox-process process))
               :name "bash-sandbox settlement"))
        process))))

;;; ---------------------------------------------------------------------------
;;; The members
;;; ---------------------------------------------------------------------------

(defmethod shell-process-done ((process bash-sandbox-process))
  "Block until PROCESS's underlying process has settled, and answer nothing."
  (let ((thread (bash-sandbox-process-thread process)))
    (when thread (eikonal.harness.threads:join-thread thread)))
  nil)

(defmethod shell-process-kill ((process bash-sandbox-process))
  "Terminate PROCESS's managed range, answering T for a newly killed process."
  (if (eq (shell-process-status process) :running)
      (progn
        (setf (shell-process-status process) :killed)
        (subprocess-handle-terminate (bash-sandbox-process-handle process))
        t)
      nil))

(defmethod shell-process-read-output ((process bash-sandbox-process))
  "Consume the output PROCESS has produced since the previous read."
  (let* ((out (subprocess-output-reader-read-from
               (bash-sandbox-process-stdout-reader process)
               (bash-sandbox-process-stdout-offset process)))
         (err (subprocess-output-reader-read-from
               (bash-sandbox-process-stderr-reader process)
               (bash-sandbox-process-stderr-offset process))))
    (setf (bash-sandbox-process-stdout-offset process) (getf out :next-offset)
          (bash-sandbox-process-stderr-offset process) (getf err :next-offset))
    (let* ((provider-failure (or (bash-sandbox-process-provider-failure-note process) ""))
           (err-text (getf err :text))
           (failure-separator (if (and (plusp (length err-text))
                                       (not (char= #\Newline
                                                   (char err-text (1- (length err-text))))))
                                  (string #\Newline)
                                  ""))
           (err-full (concatenate 'string err-text
                                  (if (plusp (length provider-failure))
                                      (concatenate 'string failure-separator provider-failure)
                                      "")))
           (out-text (getf out :text))
           ;; A single newline between sections: stdout chunks usually end with one
           ;; already; add it only when missing.
           (separator (if (and (plusp (length out-text))
                               (not (char= #\Newline
                                           (char out-text (1- (length out-text))))))
                          (string #\Newline)
                          "")))
      ;; The note is delivered once: the read above took it into the section.
      (setf (bash-sandbox-process-provider-failure-note process) nil)
      (append (list :delta
                    (concatenate 'string out-text
                                 (if (plusp (length err-full))
                                     (concatenate 'string separator "[stderr]"
                                                  (string #\Newline) err-full)
                                     ""))
                    :lossy (or (getf out :lossy) (getf err :lossy)))
              (let ((spill (getf out :spill-path)))
                (when spill (list :stdout-spill-path spill)))
              (let ((spill (getf err :spill-path)))
                (when spill (list :stderr-spill-path spill)))))))
