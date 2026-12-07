;;;; run-tests.lisp --- run every `/tests' system in this checkout
;;;;
;;;;   sbcl --non-interactive --load tools/run-tests.lisp
;;;;   tools/run-tests.sh                 # same, through the wrapper
;;;;   tools/run-tests.sh chat-* goal    # only systems whose name matches
;;;;   tools/run-tests.sh --list          # names only
;;;;
;;;; Each suite's `run-tests' epilogue signals when a check failed, so a
;;;; system that returns normally passed.  A failure is recorded and the next
;;;; suite still runs: one red suite must not hide the other 166.  The process
;;;; exits 1 if any suite failed, which is what CI gates on.
;;;;
;;;; HARNESS_TEST_ONLY holds the comma-separated filters used by the wrapper.
;;;; HARNESS_TEST_LIST=1 prints the names and exits.
;;;; HARNESS_FASL_DIR redirects the compilation cache.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(defun defsystem-names (path)
  "The defsystem names in one `.asd', in source order."
  (let ((text (uiop:read-file-string path))
        (names '())
        (start 0)
        (prefix "(defsystem \""))
    (loop for open = (search prefix text :start2 start)
          while open
          do (let* ((name-start (+ open (length prefix)))
                    (name-end (position #\" text :start name-start)))
               (if name-end
                   (progn (push (subseq text name-start name-end) names)
                          (setf start name-end))
                   (setf start (1+ open)))))
    (nreverse names)))

(defun dot-directory-p (path)
  "PATH is under a dot-directory inside the checkout (e.g. .scratch-home).

The documented test setup puts HOME inside the checkout (.scratch-home), and
that HOME holds a symlink to the whole Quicklisp tree.  `**/*.asd' would then
descend into every installed distribution and pick up third-party test systems
(serapeum/tests and friends), which are not ours to run."
  (let ((directory (namestring (uiop:pathname-directory-pathname path)))
        (root (namestring (uiop:ensure-directory-pathname *checkout*))))
    (and (> (length directory) (length root))
         (some (lambda (component)
                 (and (plusp (length component))
                      (char= (char component 0) #\.)))
               (uiop:split-string (subseq directory (length root))
                                  :separator "/")))))

(defun test-system-names ()
  "Every `defsystem' whose name ends in `/tests' or `.tests', sorted."
  (let ((names '()))
    (dolist (asd (directory (merge-pathnames "**/*.asd" *checkout*)))
      (unless (dot-directory-p asd)
        (dolist (name (defsystem-names asd))
          (when (or (and (> (length name) (length "/tests"))
                          (string= (subseq name (- (length name) (length "/tests")))
                                   "/tests"))
                    (and (> (length name) (length ".tests"))
                         (string= (subseq name (- (length name) (length ".tests")))
                                  ".tests")))
            (pushnew name names :test #'string=)))))
    (sort names #'string<)))

(defun filters ()
  (let ((raw (uiop:getenv "HARNESS_TEST_ONLY")))
    (if (and raw (plusp (length raw)))
        (remove-if (lambda (item) (zerop (length item)))
                   (mapcar (lambda (item)
                             (string-trim " " item))
                           (uiop:split-string raw :separator ",")))
        '())))

(defun matches-p (name filters)
  (or (null filters)
      (some (lambda (fragment) (search fragment name :test #'char-equal))
            filters)))

(defun main ()
  (let* ((out *standard-output*)
         (all (test-system-names))
         (filters (filters))
         (selected (remove-if-not (lambda (name) (matches-p name filters)) all)))
    (when (uiop:getenv "HARNESS_TEST_LIST")
      (dolist (name selected) (format out "~a~%" name))
      (uiop:quit 0))
    (format out "~&;; ~d test systems selected of ~d~%" (length selected) (length all))
    (let ((failed '()))
      (dolist (name selected)
        (format out "~&;; === ~a ===~%" name)
        (finish-output out)
        (handler-case
            (handler-bind ((warning #'muffle-warning))
              (let ((*compile-verbose* nil)
                    (*compile-print* nil))
                (asdf:test-system name)))
          (error (condition)
            (push (cons name (princ-to-string condition)) failed))))
      (format out "~&=== TESTS-SUMMARY selected=~d passed=~d failed=~d ===~%"
              (length selected) (- (length selected) (length failed)) (length failed))
      (dolist (entry (nreverse failed))
        (format out "FAILED ~a~%  ~a~%" (car entry) (cdr entry)))
      (uiop:quit (if failed 1 0)))))

(main)
