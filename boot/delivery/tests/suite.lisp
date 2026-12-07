;;;; suite.lisp --- the suite, its scratch roots, and its entry point
;;;;
;;;; The options cases pin the command line and the configuration file; the
;;;; reload cases pin the two things P6's exit asks for: a replaced service
;;;; definition runs after RELOAD-SERVICE, and a live standard tree keeps its
;;;; agent and session across a reload of the session store.

(in-package #:eikonal.harness.boot.delivery/tests)

(def-suite delivery-suite
  :description "The image entry, its configuration file, and hot reload.")

(in-suite delivery-suite)

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *scratch-counter* 0
  "Makes every scratch name this run mints distinct.")

(defun make-scratch-dir (&optional (label "dsh-delivery"))
  "Create a fresh directory under the temporary directory and answer its path."
  (loop with base = (string-right-trim
                     "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a-~6,'0x" base label (incf *scratch-counter*))
        when (handler-case (progn (ensure-directories-exist
                                   (uiop:ensure-directory-pathname path))
                                  t)
               (error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun cleanup-scratch ()
  "Remove every scratch root, answering the number that could not be removed."
  (let ((failures 0))
    (dolist (directory *scratch-dirs*)
      (handler-case
          (uiop:delete-directory-tree (uiop:ensure-directory-pathname directory)
                                      :validate t :if-does-not-exist :ignore)
        (error () (incf failures))))
    (setf *scratch-dirs* '())
    failures))

(define-test-runner run-tests delivery-suite "Harness delivery image"
  :cleanup #'cleanup-scratch)

(test a-production-build-locks-native-packages
  ;; RH2.4: the lock is part of the saved image, so BUILD-IMAGE applies it.  A
  ;; throwaway package proves the function walks prefixes without touching the
  ;; real native systems (which this image must keep writable for the suite).
  (let ((name "EIKONAL.HARNESS.NATIVE.PROBE-LOCK")
        (package nil))
    (setf package (make-package name :use '()))
    (unwind-protect
         (progn
           (is (not (sb-ext:package-locked-p package)))
           (eikonal.harness.boot.delivery:lock-native-packages (list name))
           (is (sb-ext:package-locked-p package)))
      (when package
        (ignore-errors (sb-ext:unlock-package package))
        (ignore-errors (delete-package package))))))
