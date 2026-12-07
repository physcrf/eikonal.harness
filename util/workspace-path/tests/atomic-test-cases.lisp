;;;; atomic-write.lisp --- replacement and lock behaviour

(in-package #:eikonal.harness.util.atomic-write/tests)

(in-suite atomic-write-suite)

;;; ---------------------------------------------------------------------------
;;; Replacement
;;; ---------------------------------------------------------------------------

(test creates-the-file-and-its-parents-with-the-stated-mode
  ;; Both modes matter: a caller that asks for a private tree must get one, and
  ;; the replacement must not widen what it replaces.
  (with-scratch (directory)
    (let ((target (merge-pathnames "nested/deep/doc.yaml" directory)))
      (write-file-atomic target (format nil "a: 1~%") :dir-mode #o700 :mode #o600)
      (is (string= (format nil "a: 1~%") (read-file target)))
      (is (= #o600 (file-mode target)))
      (is (= #o700 (file-mode (parent-directory target))))
      (is (= #o700 (file-mode (parent-directory (parent-directory target))))))))

(test creates-parents-at-the-mkdir-default-when-no-dir-mode-is-stated
  ;; Omitting DIR-MODE must not quietly produce a private tree, and must not
  ;; quietly produce a public one either.  Comparing against a directory the
  ;; standard call made states the contract without assuming a umask.
  (with-scratch (directory)
    (let ((target (merge-pathnames "nested/doc.yaml" directory))
          (reference (merge-pathnames "reference/" directory)))
      (ensure-directories-exist (merge-pathnames "probe" reference))
      (write-file-atomic target "content" :mode #o600)
      (is (string= "content" (read-file target)))
      (is (= (file-mode reference) (file-mode (parent-directory target)))))))

(test replaces-content-and-narrows-a-wider-permission-file
  (with-scratch (directory)
    (let ((target (merge-pathnames "doc.yaml" directory)))
      (write-file target "old")
      (sb-posix:chmod (namestring target) #o644)
      (write-file-atomic target "new" :mode #o600)
      (is (string= "new" (read-file target)))
      (is (= #o600 (file-mode target))))))

(test replaces-a-symlinked-target-without-writing-through
  ;; A caller writing through a name it does not control must not be redirected
  ;; to the referent.  The rename replaces the link itself.
  (with-scratch (directory)
    (let ((victim (merge-pathnames "victim" directory))
          (target (merge-pathnames "doc.yaml" directory)))
      (write-file victim "victim-content")
      (sb-posix:symlink (namestring victim) (namestring target))
      (is (symlink-p target))
      (write-file-atomic target "replaced" :mode #o600)
      (is (not (symlink-p target)))
      (is (string= "replaced" (read-file target)))
      (is (string= "victim-content" (read-file victim))))))

(test leaves-no-temp-sibling-behind
  (with-scratch (directory)
    (let ((target (merge-pathnames "doc.yaml" directory)))
      (write-file-atomic target "content" :mode #o600)
      (is (equal '("doc.yaml") (entries directory))))))

(test writes-multibyte-content-unchanged
  ;; The stream the temp file is written through states UTF-8, so a port that
  ;; lost the encoding would show up here rather than in a later session file.
  (with-scratch (directory)
    (let ((target (merge-pathnames "doc.yaml" directory))
          (content (format nil "title: 会话与状态~%")))
      (write-file-atomic target content :mode #o600)
      (is (string= content (read-file target))))))

;;; ---------------------------------------------------------------------------
;;; Writer lock
;;; ---------------------------------------------------------------------------

(test lock-runs-the-operation-and-releases-it
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory)))
      (is (string= "done" (with-file-lock (target) "done")))
      (is (null (probe-file (merge-pathnames "document.lock" directory)))))))

(test lock-releases-when-the-operation-signals
  ;; A failed commit must still let the next writer in, or one error wedges the
  ;; file for every later caller.
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory)))
      (signals simple-error
        (with-file-lock (target) (error "the commit failed")))
      (is (null (probe-file (merge-pathnames "document.lock" directory)))))))

(test lock-file-names-the-holder-and-is-private
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory)))
      (with-file-lock (target)
        (let ((lock (merge-pathnames "document.lock" directory)))
          (is (= #o600 (file-mode lock)))
          (is (string= (format nil "~a~%" (sb-posix:getpid)) (read-file lock))))))))

(test rejects-an-invalid-parent-hierarchy-before-running-the-operation
  ;; A lock that cannot be created is a failure, not contention.  Treating it as
  ;; contention would turn a bad path into a two-second wait followed by a
  ;; timeout that names the wrong problem.
  (with-scratch (directory)
    (let ((occupied (merge-pathnames "not-a-directory" directory)))
      (write-file occupied "occupied")
      ;; The name is built in one piece, because merging a bare "document"
      ;; against a file pathname would take the directory from the defaults and
      ;; quietly produce a valid path beside it.
      (let ((called nil))
        (signals sb-posix:syscall-error
          (with-file-lock ((merge-pathnames "not-a-directory/document" directory))
            (setf called t)))
        (is (not called))))))

(test a-held-lock-fails-the-contender-at-the-callers-limit
  ;; The stated limit is what bounds the wait, not the protocol default, which is
  ;; two seconds and would make this test slow rather than wrong.
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory))
          (lock (merge-pathnames "document.lock" directory)))
      (write-file lock (format nil "holder~%"))
      (let ((started (get-internal-real-time)))
        (signals file-lock-timeout
          (with-file-lock (target :wait-seconds 0.05) :never))
        (is (< (- (get-internal-real-time) started)
               internal-time-units-per-second))))))

(test a-lock-released-before-the-limit-is-acquired
  ;; The retry loop has to keep asking after a failed attempt, not give up on
  ;; the first one.
  (with-scratch (directory)
    (let* ((target (merge-pathnames "document" directory))
           (lock (merge-pathnames "document.lock" directory))
           (releaser (progn
                       (write-file lock (format nil "holder~%"))
                       (sb-thread:make-thread
                        (lambda ()
                          (sleep 0.2)
                          (ignore-errors (delete-file lock)))))))
      (unwind-protect
           (is (eq :acquired (with-file-lock (target :wait-seconds 5) :acquired)))
        (sb-thread:join-thread releaser)))))

(test a-timed-out-contender-leaves-the-holders-lock-alone
  ;; Expiry must not remove a lock it does not own, or a slow holder would lose
  ;; the lock while still working and two writers would interleave.
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory))
          (lock (merge-pathnames "document.lock" directory)))
      (write-file lock (format nil "holder~%"))
      (signals file-lock-timeout
        (with-file-lock (target :wait-seconds 0.05) :never))
      (is (probe-file lock))
      (is (string= (format nil "holder~%") (read-file lock))))))

(test a-lock-left-by-a-dead-process-is-reclaimed
  ;; A crash after the exclusive create used to wedge the file forever.  The
  ;; token names the holder, so a successor can ask the kernel and reclaim it.
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory))
          (lock (merge-pathnames "document.lock" directory)))
      ;; 9999999 is above Linux's pid_max, so the kernel answers ESRCH.
      (write-file lock (format nil "~a~%" 9999999))
      (is (eq :acquired (with-file-lock (target :wait-seconds 1) :acquired)))
      (is (null (probe-file lock))))))

(test a-live-holders-lock-is-not-reclaimed
  ;; Recovery must not steal a lock whose pid still exists; a slow holder would
  ;; otherwise lose it while still working.
  (with-scratch (directory)
    (let ((target (merge-pathnames "document" directory))
          (lock (merge-pathnames "document.lock" directory)))
      (write-file lock (format nil "~a~%" (sb-posix:getpid)))
      (signals file-lock-timeout
        (with-file-lock (target :wait-seconds 0.05) :never))
      (is (probe-file lock))
      (is (string= (format nil "~a~%" (sb-posix:getpid)) (read-file lock))))))


(defun eikonal.harness.util.workspace-path/tests::run-tests ()
  "Run workspace-path, home-paths and atomic-write suites."
  (let ((workspace (run 'eikonal.harness.util.workspace-path/tests::workspace-path-suite))
        (home (run 'eikonal.harness.util.workspace-path/tests::home-paths-suite))
        (atomic (run 'eikonal.harness.util.workspace-path/tests::atomic-write-suite)))
    (explain! workspace)
    (explain! home)
    (explain! atomic)
    (unless (and (results-status workspace) (results-status home) (results-status atomic))
      (error "path util tests failed."))))
