;;;; debt-report.lisp --- make RH2.6's cleanup debt countable.
;;;;
;;;;   sbcl --non-interactive --load tools/debt-report.lisp            # print
;;;;   sbcl --non-interactive --load tools/debt-report.lisp -- --write # docs/debt.sexp
;;;;
;;;; Counts, from the tree rather than from prose:
;;;;   * test-only directories: a directory whose *.asd only defines /tests
;;;;     systems (the 41 RH2 named; new ones show up here);
;;;;   * non-test source files over 800 lines, with their line counts;
;;;;   * the standard driver tree (boot/standard-driver/src/tree.lisp);
;;;;   * the v0 codec that RH2.6 wants out of the prod umbrella.
;;;; Not a gate: the numbers are the debt, and a change says whether it grew.
(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" *load-truename*))

(defparameter *root* (uiop:getcwd))
(defparameter *skip* '("_harness-fasl" ".git" "vendor" "_reference" "dist"))

(defun skipped-p (path)
  (some (lambda (name) (member name (pathname-directory path) :test #'string=))
        *skip*))

(defun source-files (type)
  (let ((files '()))
    (labels ((walk (directory)
               (dolist (file (uiop:directory-files directory))
                 (when (and (string= (pathname-type file) type)
                            (not (skipped-p file)))
                   (push file files)))
               (dolist (sub (uiop:subdirectories directory))
                 (unless (skipped-p sub)
                   (walk sub)))))
      (walk *root*))
    (sort files #'string< :key #'namestring)))

(defun file-lines (path)
  (with-open-file (in path :direction :input :external-format :utf-8
                          :element-type 'character)
    (loop for line = (read-line in nil nil)
          while line count line)))

(defun asd-system-names (path)
  (let ((names '()))
    (with-open-file (in path :direction :input :if-does-not-exist nil)
      (when in
        (loop for form = (read in nil :eof)
              until (eq form :eof)
              when (and (consp form) (string-equal (string (first form)) "DEFSYSTEM"))
                do (pushnew (second form) names :test #'string=))))
    names))

(defun tests-system-name-p (name)
  (and (stringp name)
       (or (uiop:string-suffix-p name "/tests")
           (uiop:string-suffix-p name ".tests"))))

(defun test-only-directories ()
  "Directories that define at least one system and only test systems.

A directory can hold several .asd files (a source system and a separate tests
.asd).  Group the systems by directory first: counting each .asd on its own
reported a directory as test-only when only its tests .asd was, which made the
number look larger than the debt."
  (let ((by-directory (make-hash-table :test #'equal)))
    (dolist (path (source-files "asd"))
      (let ((directory (namestring (uiop:pathname-directory-pathname path))))
        (dolist (name (asd-system-names path))
          (pushnew name (gethash directory by-directory) :test #'string=))))
    (let ((result '()))
      (maphash (lambda (directory names)
                 (when (and names (every #'tests-system-name-p names))
                   (push (list directory (sort (copy-list names) #'string<))
                         result)))
               by-directory)
      (sort result #'string< :key #'first))))

(defun large-source-files (&optional (limit 800))
  (let ((rows '()))
    (dolist (path (source-files "lisp"))
      (let ((lines (file-lines path)))
        (when (and (> lines limit)
                   (not (member "tests" (pathname-directory path) :test #'string=)))
          (push (cons lines (enough-namestring path *root*)) rows))))
    (sort rows #'> :key #'car)))

(defun debt (&key (write nil))
  (let* ((large (large-source-files))
         (test-only (test-only-directories))
         (tree (merge-pathnames "boot/standard-driver/src/tree.lisp" *root*))
         (v0 (merge-pathnames "session/session-format-v3-to-v4/src/v0-payload-validation.lisp"
                              *root*))
         (facts (list :date (multiple-value-bind (second minute hour day month year)
                                (get-decoded-time)
                              (declare (ignore second minute hour))
                              (format nil "~4,'0d-~2,'0d-~2,'0d" year month day))
                      :large-file-count (length large)
                      :largest (subseq large 0 (min 12 (length large)))
                      :test-only-directory-count (length test-only)
                      :test-only-directories test-only
                      :tree-lines (and (probe-file tree) (file-lines tree))
                      :v0-codec-lines (and (probe-file v0) (file-lines v0)))))
    (when write
      (with-open-file (out (merge-pathnames "docs/debt.sexp" *root*)
                           :direction :output :if-exists :supersede
                           :external-format :utf-8)
        (let ((*print-pretty* t) (*print-case* :downcase) (*print-readably* nil))
          (write facts :stream out)
          (terpri out))))
    (format t "~&DEBT large=~d test-only=~d tree=~@[~d~] v0=~@[~d~]~%"
            (length large) (length test-only)
            (getf facts :tree-lines) (getf facts :v0-codec-lines))
    facts))

(debt :write (not (null (member "--write" (uiop:command-line-arguments)
                                :test #'string=))))
