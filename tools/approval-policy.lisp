;;;; approval-policy.lisp --- generate the preset table of docs/approval-policy.md.
;;;;
;;;;   sbcl --non-interactive --load tools/approval-policy.lisp
;;;;   sbcl --non-interactive --load tools/approval-policy.lisp -- --check
;;;;
;;;; The table comes from native.permission-presets' shipped default table, the
;;;; same value the service applies.  The doc used to repeat it by hand and had
;;;; drifted on what :ask means; the generated block cannot.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.native.permission-presets"))

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*))))

(defparameter *document* (merge-pathnames "docs/approval-policy.md" *checkout*))
(defparameter *begin* "<!-- BEGIN GENERATED: presets -->")
(defparameter *end* "<!-- END GENERATED: presets -->")

(defun keyword-text (value)
  "VALUE as `:lowercase` — the spelling the docs and the API use."
  (format nil ":~(~a~)" value))

(defun table ()
  "The Markdown table the shipped preset table implies."
  (with-output-to-string (out)
    (format out "| 预设 | 沙箱 | 审批 |~%")
    (format out "| :--- | :--- | :--- |~%")
    (loop for (name spec) on eikonal.harness.native.permission-presets::+default-presets+
                            by #'cddr
          do (format out "| `~a` | `~a` | `~a` |~%"
                     name
                     (keyword-text
                      (eikonal.harness.native.permission-presets:preset-spec-sandbox spec))
                     (keyword-text
                      (eikonal.harness.native.permission-presets:preset-spec-approval
                       spec))))))

(defun strip-newline (string)
  (string-right-trim '(#\Newline #\Return) string))

(defun generated-block ()
  (format nil "~a~%~a~a~%" *begin* (table) *end*))

(defun read-document ()
  (uiop:read-file-string *document*))

(defun current-block (text)
  (let ((start (search *begin* text))
        (finish (search *end* text)))
    (when (and start finish)
      (subseq text start (+ finish (length *end*))))))

(defun write-block (text)
  (let* ((block (current-block text))
         (new (generated-block)))
    (unless block
      (error "approval-policy: markers missing in ~a" *document*))
    (with-open-file (stream *document* :direction :output
                                         :if-exists :supersede)
      (write-string (substitute new block text :test #'string=) stream))
    new))

(defun check ()
  (let* ((text (read-document))
         (current (current-block text))
         (expected (generated-block)))
    (cond ((null current)
           (format t "~&APPROVAL-POLICY-MISSING markers in ~a~%" *document*)
           1)
          ((string= (strip-newline current) (strip-newline expected))
           (format t "~&APPROVAL-POLICY-OK~%")
           0)
          (t
           (format t "~&APPROVAL-POLICY-MISMATCH~% current: ~%~a~% expected: ~%~a~%"
                   current expected)
           1))))

(unless (member :eikonal-approval-policy-loaded *features*)
  (let ((arguments (uiop:command-line-arguments)))
    (cond ((member "--check" arguments :test #'string=)
           (uiop:quit (check)))
          (t
           (let ((block (write-block (read-document))))
             (format t "~&APPROVAL-POLICY written~%~a~%" block))))))
