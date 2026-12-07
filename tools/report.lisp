;;;; report.lisp --- the checkout's facts, read from ASDF rather than a regex.
;;;;
;;;;   sbcl --non-interactive --load tools/report.lisp
;;;;   sbcl --non-interactive --load tools/report.lisp -- --check
;;;;
;;;; ASDF already knows which systems exist, which are tests, and which files
;;;; belong to each; Python text scans only guessed.  This script loads every
;;;; `.asd' as a definition (no components are compiled), then answers the
;;;; counts docs quote.  `--check` compares the regenerated plist with
;;;; docs/facts.sexp and exits non-zero when they differ, which is the
;;;; regeneration-diff the RH2.3 plan asks for.
;;;;
;;;; Sources and tests are classified by ASDF's own names: `/tests` and `.tests`
;;;; systems are tests, everything else is a source system.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*)))
  "This checkout's root (this file lives in tools/).")

(defun asd-files ()
  "Every `.asd' under *CHECKOUT*, skipping build/cache trees."
  (let ((result '()))
    (labels ((walk (directory)
               (dolist (sub (uiop:subdirectories directory))
                 (let ((name (car (last (pathname-directory sub)))))
                   (unless (or (member name '(".git" "_harness-fasl" "_eikonal-fasl"
                                              "dist" "vendor" "_reference")
                               :test #'string-equal)
                               (and (plusp (length name)) (char= (char name 0) #\.)))
                     (dolist (asd (uiop:directory-files sub "*.asd"))
                       (push asd result))
                     (walk sub))))))
      (dolist (asd (uiop:directory-files *checkout* "*.asd"))
        (push asd result))
      (walk *checkout*))
    (sort result #'string< :key #'namestring)))

(defun load-definitions ()
  "Load every `.asd' definition so ASDF's registry knows the checkout."
  (dolist (asd (asd-files))
    (handler-case (asdf:load-asd asd)
      (error (condition)
        (format *error-output* "~&report: cannot read ~a: ~a~%" asd condition)))))

(defun test-system-p (name)
  (or (uiop:string-suffix-p name "/tests")
      (uiop:string-suffix-p name ".tests")))

(defun system-files (system)
  "The source files SYSTEM's component tree declares."
  (let ((files '()))
    (labels ((walk (component)
               (when (typep component 'asdf:source-file)
                 (push (asdf:component-pathname component) files))
               (when (typep component 'asdf:parent-component)
                 (dolist (child (asdf:component-children component))
                   (walk child)))))
      (walk system))
    files))

(defun facts ()
  "The plist docs quote: systems, tests, and their file counts."
  (load-definitions)
  (let ((source-systems '())
        (test-systems '())
        (source-files 0)
        (test-files 0))
    (dolist (name (asdf:registered-systems))
      (let* ((system (asdf:find-system name nil))
             (source (and system (asdf:system-source-file system)))
             (ours (and source
                        (uiop:subpathp source *checkout*)))
             (files (and ours (length (system-files system)))))
        (when (and ours files)
          (if (test-system-p name)
              (progn (push name test-systems) (incf test-files files))
              (progn (push name source-systems) (incf source-files files))))))
    (list :date (multiple-value-bind (second minute hour day month year)
                    (decode-universal-time (get-universal-time))
                  (declare (ignore second minute hour))
                  (format nil "~4,'0d-~2,'0d-~2,'0d" year month day))
          :source-systems (length source-systems)
          :test-systems (length test-systems)
          :source-files source-files
          :test-files test-files
          :native-directories
          (length (uiop:subdirectories (merge-pathnames "native/" *checkout*))))))

(defun facts-file ()
  (merge-pathnames "docs/facts.sexp" *checkout*))

(defun write-facts (value)
  (with-open-file (stream (facts-file) :direction :output
                                        :if-exists :supersede
                                        :if-does-not-exist :create)
    (let ((*print-pretty* t))
      (pprint value stream)))
  value)

(defun same-facts-p (a b)
  "Whether A and B agree on every fact; the :DATE stamp may differ."
  (equal (loop for (key value) on a by #'cddr
               unless (eq key :date) append (list key value))
         (loop for (key value) on b by #'cddr
               unless (eq key :date) append (list key value))))

(defun read-facts ()
  (with-open-file (stream (facts-file) :direction :input)
    (read stream)))

(defun main ()
  (let* ((arguments (uiop:command-line-arguments))
         (check (member "--check" arguments :test #'string=))
         (value (facts))
         (stored (and (probe-file (facts-file)) (read-facts))))
    (if check
        (cond ((null stored)
               (format t "~&FACTS-MISSING: run tools/report.lisp to write ~a~%"
                       (facts-file))
               (uiop:quit 1))
              ((not (same-facts-p value stored))
               (format t "~&FACTS-MISMATCH~% current: ~s~% stored:  ~s~%" value stored)
               (uiop:quit 1))
              (t (format t "~&FACTS-OK ~s~%" value)))
        (progn
          (write-facts value)
          (format t "~&FACTS written to ~a~%~s~%" (facts-file) value)
          (format t "~&systems ~d source / ~d tests~%files   ~d source / ~d tests~%"
                  (getf value :source-systems) (getf value :test-systems)
                  (getf value :source-files) (getf value :test-files))))))

(main)
