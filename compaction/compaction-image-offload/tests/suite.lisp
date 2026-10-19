;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.compaction.compaction-image-offload/tests)

(def-suite image-offload-suite
  :description "The image/offload message projection and the two pure helpers around it.")

(in-suite image-offload-suite)

;;; ---------------------------------------------------------------------------
;;; Failure readers
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

Every refusal in this package carries the `image/offload' prefix and then the
wording the original threw, so the report is what a case matches."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

;;; ---------------------------------------------------------------------------
;;; Content blocks
;;; ---------------------------------------------------------------------------

(defun attachment (&optional name)
  "An image attachment, named when NAME is given as the original's fixtures are."
  (let ((base (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\a))
                    :media-type "image/png" :bytes 1 :width 1 :height 1)))
    (if name (append base (list :name name)) base)))

(defun image-block (&optional name)
  "One image content block; NAME is recorded on the attachment when given."
  (list :type :image :attachment (attachment name)))

(defun text-block (text)
  "One text content block holding TEXT."
  (list :type :text :text text))

(defun tool-result-block (call-id content)
  "One nested tool-result content block for CALL-ID over CONTENT."
  (list :type :tool-result :tool-call-id call-id :content content))

;;; ---------------------------------------------------------------------------
;;; Sessions and appends
;;; ---------------------------------------------------------------------------

(defun projections ()
  "A projection list holding the one definition this package publishes."
  (make-projection-list (list +image-offload-projection+)))

(defun offload-session (&optional (id "offload"))
  "A detached session that interprets `image/offload', as the original's
harness creates one."
  (session-create id :projections (projections)))

(defun append-input (session content)
  "Append one user-role message over CONTENT to SESSION and answer the event."
  (session-append session :user/message
                  (create-user-message content (list :kind :user))
                  :surface-op :append))

(defun surface-nodes (session)
  "SESSION's current surface event sequences, in model-visible order."
  (surface-manager-nodes (session-surface session)))

;;; ---------------------------------------------------------------------------
;;; Reading selections back
;;; ---------------------------------------------------------------------------

(defun marked (session)
  "Whether each image in SESSION's derived messages is offloaded, depth-first."
  (let ((result '()))
    (labels ((visit (content)
               (loop for block across content
                     do (cond ((eq (getf block :type) :image)
                               (setf result
                                     (nconc result (list (eq (getf block :offloaded) t)))))
                              ((eq (getf block :type) :tool-result)
                               (visit (getf block :content)))))))
      (loop for message across (session-derive-messages session)
            do (visit (getf message :content))))
    result))

(defun offloaded-image-names (session)
  "The attachment names of every offloaded image in SESSION's derived messages."
  (let ((names '()))
    (labels ((visit (content)
               (loop for block across content
                     do (cond ((eq (getf block :type) :image)
                               (when (eq (getf block :offloaded) t)
                                 (setf names
                                       (nconc names
                                              (list (getf (getf block :attachment) :name))))))
                              ((eq (getf block :type) :tool-result)
                               (visit (getf block :content)))))))
      (loop for message across (session-derive-messages session)
            do (visit (getf message :content))))
    names))

(defun decisions (session)
  "The payloads of SESSION's `image/offload' events, in log order."
  (loop for event across (session-events session)
        when (eq (event-type event) :image/offload)
          collect (event-data event)))

;;; ---------------------------------------------------------------------------
;;; The malformed-decision corpus
;;; ---------------------------------------------------------------------------
;;; One entry per malformed selection the original's `it.each' table names, built
;;; at load time so the keyword, the empty object, and the vectors are values.

(defparameter +malformed-selections+
  (list (cons "null" 'null)
        (cons "the empty object" +empty-object+)
        (cons "an empty targets array" (list :targets (vector)))
        (cons "a non-array targets value" (list :targets "bad"))
        (cons "a null target" (list :targets (vector 'null)))
        (cons "an empty imageIndexes array"
              (list :targets (vector (list :seq 0 :image-indexes (vector)))))
        (cons "an extra target key"
              (list :targets (vector (list :seq 0 :image-indexes (vector 0) :extra t))))
        (cons "an extra data key"
              (list :targets (vector (list :seq 0 :image-indexes (vector 0))) :extra t))
        (cons "a negative seq"
              (list :targets (vector (list :seq -1 :image-indexes (vector 0)))))
        (cons "a negative index"
              (list :targets (vector (list :seq 0 :image-indexes (vector -1)))))
        (cons "a fractional index"
              (list :targets (vector (list :seq 0 :image-indexes (vector 0.5)))))
        (cons "a stringified index"
              (list :targets (vector (list :seq 0 :image-indexes (vector "0")))))
        (cons "descending indexes"
              (list :targets (vector (list :seq 0 :image-indexes (vector 1 0)))))
        (cons "a repeated index"
              (list :targets (vector (list :seq 0 :image-indexes (vector 0 0)))))
        (cons "an index past the last image"
              (list :targets (vector (list :seq 0 :image-indexes (vector 2)))))
        (cons "a seq that is not on the surface"
              (list :targets (vector (list :seq 1 :image-indexes (vector 0)))))
        (cons "a duplicate target seq"
              (list :targets (vector (list :seq 0 :image-indexes (vector 0))
                                     (list :seq 0 :image-indexes (vector 1))))))
  "Every malformed selection the projection must refuse at append and replay.")

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'image-offload-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness compaction image-offload Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness compaction image-offload test suite failed."))
    passed))
