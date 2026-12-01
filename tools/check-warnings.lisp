;;;; check-warnings.lisp --- refuse a compile warning in project code
;;;;
;;;;   sbcl --non-interactive --load tools/check-warnings.lisp
;;;;
;;;; The umbrella build muffles warnings, so a new undefined variable or an
;;;; unbound constant lands silently.  This check builds both umbrellas from an
;;;; empty cache with a handler around every compile and records the warnings.
;;;; SBCL binds `*compile-file-truename*' while compiling a file, which is what
;;;; attributes a warning to the project file that produced it; a warning with
;;;; no file binding came from loading an already-compiled fasl.
;;;;
;;;; Failure policy:
;;;;   * a project WARNING (not a style-warning) fails the check;
;;;;   * a load-time non-style WARNING fails it too, because the project could
;;;;     have emitted it;
;;;;   * a project STYLE-WARNING is reported but never fails the check: with the
;;;;     migration frozen there is no style budget to ratchet against;
;;;;   * vendored third-party files (`cordis', `schemastery', companions,
;;;;     `cosmokit') and anything outside the checkout are reported and ignored.
;;;;
;;;; The build uses `_harness-fasl/warnings/' (or HARNESS_FASL_DIR's
;;;; `warnings/'), so it never deletes the cache the test runner uses.
;;;; HARNESS_WARN_REUSE=1 keeps that cache.
;;;;
;;;; Exit codes: 0 no project defect; 1 at least one.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(defparameter *umbrellas*
  (let ((override (uiop:getenv "HARNESS_WARN_UMBRELLAS")))
    (if (and override (plusp (length override)))
        (uiop:split-string override :separator ",")
        '("eikonal.harness" "eikonal.harness.host"))))
(defparameter *third-party-directories*
  '("cordis" "cordis-include" "cordis-loader" "cordis-logger-console"
    "cordis-timer" "cosmokit" "schemastery")
  "Top-level checkout directories whose warnings are not failures here.")
(defparameter *project-warnings* '())
(defparameter *style-warnings* '())
(defparameter *load-warnings* '())
(defparameter *load-style-warnings* '())
(defparameter *third-party-count* 0)
(defparameter *compile-errors* '())

(defun checkout-relative (pathname)
  "PATHNAME's first directory below the checkout, or NIL when it is outside."
  (when pathname
    (let* ((file (ignore-errors (namestring (truename pathname))))
           (root (namestring (truename *checkout*))))
      (when (and file root (uiop:string-prefix-p root file) (> (length file) (length root)))
        (let* ((relative (subseq file (length root)))
               (slash (position #\/ relative)))
          (if slash (subseq relative 0 slash) relative))))))

(defun project-file-p (pathname)
  "Whether PATHNAME is this port's own source rather than vendored code."
  (let ((directory (checkout-relative pathname)))
    (and directory
         (not (member directory *third-party-directories* :test #'string-equal)))))

(defun redefinition-warning-p (condition)
  "A DEFMACRO/DEFUN redefinition is a normal reload artifact, not a defect."
  (search "REDEFINITION" (symbol-name (type-of condition))))

(defun note-warning (condition)
  (let* ((file *compile-file-truename*)
         (text (princ-to-string condition))
         (entry (list (and file (namestring file)) (type-of condition) text))
         (style (typep condition 'style-warning)))
    (cond
      ((redefinition-warning-p condition) nil)
      ((null file) (if style
                       (push entry *load-style-warnings*)
                       (push entry *load-warnings*)))
      ((not (project-file-p file)) (incf *third-party-count*))
      (style (push entry *style-warnings*))
      (t (push entry *project-warnings*)))
    ;; Keep the build moving and keep SBCL's source excerpt off the report; this
    ;; script prints one line per warning itself.
    (muffle-warning condition)))

(defun main ()
  (let ((out *standard-output*)
        (cache (merge-pathnames "warnings/" *fasl*)))
    (unless (uiop:getenv "HARNESS_WARN_REUSE")
      (uiop:delete-directory-tree (uiop:ensure-directory-pathname cache)
                                  :validate t :if-does-not-exist :ignore))
    (use-fasl-directory cache)
    (format out "~&;; warnings cache: ~a~%" cache)
    (handler-case
        (handler-bind
            ((warning #'note-warning)
             (error (lambda (condition)
                      (push (list (and *compile-file-truename*
                                       (namestring *compile-file-truename*))
                                  (princ-to-string condition))
                            *compile-errors*))))
          (let ((*compile-verbose* nil)
                (*compile-print* nil))
            (dolist (umbrella *umbrellas*)
              (asdf:load-system umbrella))))
      (error () nil))
    ;; One file can be loaded more than once in a build, so SBCL can re-signal
    ;; the same deferred style warning.  Count distinct defects, not how many
    ;; times the loader happened to reach them.
    (setf *project-warnings* (remove-duplicates *project-warnings* :test #'equal)
          *style-warnings* (remove-duplicates *style-warnings* :test #'equal)
          *load-warnings* (remove-duplicates *load-warnings* :test #'equal)
          *load-style-warnings* (remove-duplicates *load-style-warnings*
                                                  :test #'equal))
    (when *project-warnings*
      (format out "~&=== WARNINGS (project) ===~%")
      (dolist (entry (reverse *project-warnings*))
        (format out "~a~%  [~a] ~a~%" (first entry) (second entry) (third entry))))
    (when *style-warnings*
      (format out "~&=== STYLE-WARNINGS (project, reported only) ===~%")
      (dolist (entry (reverse *style-warnings*))
        (format out "~a~%  [~a] ~a~%" (first entry) (second entry) (third entry))))
    (when *load-warnings*
      (format out "~&=== WARNINGS (load-time) ===~%")
      (dolist (entry (reverse *load-warnings*))
        (format out "  [~a] ~a~%" (second entry) (third entry))))
    (when *load-style-warnings*
      (format out "~&=== STYLE-WARNINGS (load-time, third-party) ===~%")
      (dolist (entry (reverse *load-style-warnings*))
        (format out "  [~a] ~a~%" (second entry) (third entry))))
    (when *compile-errors*
      (format out "~&=== COMPILE-ERRORS ===~%")
      (dolist (entry (reverse *compile-errors*))
        (format out "~a~%  ~a~%" (first entry) (second entry))))
    (let* ((style-count (length *style-warnings*))
           (failed (or *project-warnings* *load-warnings* *compile-errors*)))
      (format out "~&=== WARNINGS-~a project=~d style=~d load=~d load-style=~d third-party=~d errors=~d ===~%"
              (if failed "FAILED" "OK")
              (length *project-warnings*) style-count
              (length *load-warnings*) (length *load-style-warnings*)
              *third-party-count* (length *compile-errors*))
      (uiop:quit (if failed 1 0)))))

(main)
