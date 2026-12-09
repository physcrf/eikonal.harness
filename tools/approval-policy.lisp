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
  ;; RH3.4 merged permission-presets into native.commands; the package
  ;; kept its name, so the reads below still name eikonal.harness.native.permission-presets.
  (asdf:load-system "eikonal.harness.native.commands")
  (asdf:load-system "eikonal.harness.native.user-approval"))

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*))))

(defparameter *document* (merge-pathnames "docs/approval-policy.md" *checkout*))
(defparameter *begin* "<!-- BEGIN GENERATED: presets -->")
(defparameter *end* "<!-- END GENERATED: presets -->")
(defparameter *safety-begin* "<!-- BEGIN GENERATED: safety -->")
(defparameter *safety-end* "<!-- END GENERATED: safety -->")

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

(defun safety-table ()
  "The policy's decision table for the four tool safety classes."
  (with-output-to-string (out)
    (format out "| 安全类别 | `:ask` 会问吗 | `:never` 会问吗 |~%")
    (format out "| :--- | :--- | :--- |~%")
    (dolist (safety '(:read :session :write :execute :network :unknown))
      (format out "| `~a` | ~a | ~a |~%"
              (keyword-text safety)
              (if (eikonal.harness.native.user-approval:approval-required-p
                   :ask safety)
                  "是" "否")
              (if (eikonal.harness.native.user-approval:approval-required-p
                   :never safety)
                  "是" "否")))))

(defun strip-newline (string)
  (string-right-trim '(#\Newline #\Return) string))

(defun generated-block ()
  (format nil "~a~%~a~a~%" *begin* (table) *end*))

(defun generated-safety-block ()
  (format nil "~a~%~a~a~%" *safety-begin* (safety-table) *safety-end*))

(defun read-document ()
  (uiop:read-file-string *document*))

(defun current-block (text)
  (let ((start (search *begin* text))
        (finish (search *end* text)))
    (when (and start finish)
      (subseq text start (+ finish (length *end*))))))

(defun replace-marked (text begin-marker end-marker content)
  "TEXT with the region from BEGIN-MARKER through END-MARKER replaced by CONTENT."
  (let ((start (search begin-marker text))
        (finish (search end-marker text)))
    (unless (and start finish)
      (error "approval-policy: markers missing in ~a" *document*))
    (concatenate 'string
                 (subseq text 0 start)
                 content
                 (subseq text (+ finish (length end-marker))))))

(defun write-block (text)
  (let ((new (replace-marked text *begin* *end* (generated-block))))
    (setf new (replace-marked new *safety-begin* *safety-end*
                              (generated-safety-block)))
    (with-open-file (stream *document* :direction :output
                                         :if-exists :supersede)
      (write-string new stream))
    new))

(defun check ()
  (let* ((text (read-document))
         (current (current-block text))
         (expected (generated-block))
         (safety-current (let ((start (search *safety-begin* text))
                               (finish (search *safety-end* text)))
                           (and start finish
                                (subseq text start
                                        (+ finish (length *safety-end*))))))
         (safety-expected (generated-safety-block)))
    (cond ((or (null current) (null safety-current))
           (format t "~&APPROVAL-POLICY-MISSING markers in ~a~%" *document*)
           1)
          ((and (string= (strip-newline current) (strip-newline expected))
                (string= (strip-newline safety-current)
                         (strip-newline safety-expected)))
           (format t "~&APPROVAL-POLICY-OK~%")
           0)
          (t
           (format t "~&APPROVAL-POLICY-MISMATCH~% current: ~%~a~% expected: ~%~a~%"
                   current expected)
           (format t "~& safety current: ~%~a~% safety expected: ~%~a~%"
                   safety-current safety-expected)
           1))))

(unless (member :eikonal-approval-policy-loaded *features*)
  (let ((arguments (uiop:command-line-arguments)))
    (cond ((member "--check" arguments :test #'string=)
           (uiop:quit (check)))
          (t
           (let ((block (write-block (read-document))))
             (format t "~&APPROVAL-POLICY written~%~a~%" block))))))
