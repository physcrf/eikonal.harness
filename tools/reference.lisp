;;;; reference.lisp --- API tables generated from the loaded image (RH2.3).
;;;;
;;;;   sbcl --non-interactive --load tools/reference.lisp
;;;;
;;;; For each system below, load it, walk the external symbols of its packages,
;;;; and write a Markdown table: kind, name, lambda list / slots, and the first
;;;; line of its docstring.  The answer is generated, so a package change shows
;;;; up as a diff; tools/check-reference.lisp does that comparison.
;;;;
;;;; A system's packages are listed here rather than guessed: a package can be
;;;; defined in a file another system owns, and a wrong guess would silently
;;;; publish another system's exports.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(require :sb-introspect)

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*))))

(defvar *collected* nil)

(defparameter *systems*
  '(("eikonal.harness.native.tools"
     :packages ("EIKONAL.HARNESS.NATIVE.TOOLS"))
    ("eikonal.harness.boot.turn"
     :packages ("EIKONAL.HARNESS.BOOT.TURN"))
    ("eikonal.harness.native.host"
     :packages ("EIKONAL.HARNESS.NATIVE.HOST"))
    ("eikonal.harness.native.session"
     :packages ("EIKONAL.HARNESS.NATIVE.SESSION"))
    ("eikonal.harness.native.user-approval"
     :packages ("EIKONAL.HARNESS.NATIVE.USER-APPROVAL")))
  "The systems this slice documents, with the packages their exports live in.")

(defun first-line (string)
  (when string
    (let ((newline (position #\Newline string)))
      (string-trim '(#\Space #\Tab #\Return)
                   (if newline (subseq string 0 newline) string)))))

(defun slot-summary (class)
  "The slot names of CLASS, in declaration order, or NIL for non-standard classes."
  (handler-case
      (when (typep class 'sb-mop:standard-class)
        (format nil "~{~a~^, ~}"
                (mapcar (lambda (slot)
                          (string-downcase
                           (symbol-name (sb-mop:slot-definition-name slot))))
                        (sb-mop:class-slots class))))
    (error () nil)))

(defun classify (symbol)
  "One table row for SYMBOL, or NIL when it exports no documented kind."
  (cond
    ((macro-function symbol)
     (list symbol "macro" (sb-introspect:function-lambda-list
                           (macro-function symbol))
           (documentation symbol 'function)))
    ((and (fboundp symbol)
          (typep (fdefinition symbol) 'generic-function))
     (list symbol "generic"
           (sb-introspect:function-lambda-list (fdefinition symbol))
           (documentation symbol 'function)))
    ((fboundp symbol)
     (list symbol "function"
           (sb-introspect:function-lambda-list (fdefinition symbol))
           (documentation symbol 'function)))
    ((find-class symbol nil)
     (let ((class (find-class symbol)))
       (list symbol
             (if (ignore-errors (subtypep (sb-mop:class-name class) 'condition))
                 "condition" "class")
             (slot-summary class)
             (documentation symbol 'type))))
    ((boundp symbol)
     (list symbol "variable" nil (documentation symbol 'variable)))
    (t nil)))

(defun escape-cell (value)
  "VALUE as one table cell: pipes cannot break the row, newlines become spaces."
  (if value
      (with-output-to-string (out)
        (let ((previous-space nil))
          (loop for character across (princ-to-string value)
                do (cond ((member character '(#\Newline #\Return #\Tab #\Space))
                          (unless previous-space
                            (write-char #\Space out)
                            (setf previous-space t)))
                         (t
                          (setf previous-space nil)
                          (write-char (if (char= character #\|) #\' character)
                                      out))))))
      ""))

(defun package-rows (package)
  (let ((rows '()))
    (do-external-symbols (symbol package)
      (let ((row (classify symbol)))
        (when row (push row rows))))
    (sort rows #'string-lessp :key (lambda (row) (symbol-name (first row))))))

(defun system-markdown (system packages)
  (with-output-to-string (out)
      (format out "# ~a~%~%" system)
      (format out "> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。~%~%")
      (dolist (package-name packages)
        (let ((package (find-package package-name)))
          (unless package
            (error "reference: package ~a is not loaded" package-name))
          (format out "## ~a~%~%" package-name)
          (format out "| 种类 | 名字 | 签名 / 槽 | 文档首行 |~%")
          (format out "| --- | --- | --- | --- |~%")
          (dolist (row (package-rows package))
            (destructuring-bind (symbol kind signature doc) row
              (declare (ignore symbol))
              (format out "| ~a | `~a` | ~a | ~a |~%"
                      kind
                      (string-downcase (symbol-name (first row)))
                      (escape-cell signature)
                      (escape-cell (first-line doc)))))
          (format out "~%")))))

(defun reference-path (name)
  (merge-pathnames (format nil "docs/reference/~a.md" name) *checkout*))

(defun generate ()
  "Answer an alist of (PATH . CONTENT) for every documented system."
  (dolist (entry *systems*)
    (handler-bind ((warning #'muffle-warning))
      (asdf:load-system (first entry)))
    (let* ((packages (getf (rest entry) :packages))
           (content (system-markdown (first entry) packages)))
      (push (cons (reference-path
                   (string-downcase (substitute #\- #\/ (first entry))))
                  content)
            *collected*)))
  (nreverse *collected*))

(defun write-reference ()
  (ensure-directories-exist (reference-path "x"))
  (let ((generated (generate)))
    (dolist (pair generated)
      (with-open-file (stream (car pair) :direction :output
                                            :if-exists :supersede
                                            :if-does-not-exist :create)
        (write-string (cdr pair) stream)))
    (dolist (pair generated)
      (format t "~&REFERENCE wrote ~a (~d chars)~%" (car pair) (length (cdr pair))))
    generated))

(defun check-reference ()
  "Regenerate in memory and compare with the files; answer the mismatch count."
  (let ((generated (generate))
        (mismatches 0))
    (dolist (pair generated)
      (let ((path (car pair))
            (expected (cdr pair)))
        (if (not (probe-file path))
            (progn (incf mismatches)
                   (format t "~&REFERENCE-MISSING ~a~%" path))
            (let ((actual (uiop:read-file-string path)))
              (if (string= actual expected)
                  (format t "~&REFERENCE-OK ~a~%" path)
                  (progn (incf mismatches)
                         (format t "~&REFERENCE-MISMATCH ~a~%" path)))))))
    mismatches))

(defun main ()
  (if (member "--check" (uiop:command-line-arguments) :test #'string=)
      (uiop:quit (if (zerop (check-reference)) 0 1))
      (write-reference)))

;; tools/check-reference.lisp loads this file with the feature pushed, so the
;; definitions are available without a second copy of the generator.
(unless (member :eikonal-reference-loaded *features*)
  (main))
