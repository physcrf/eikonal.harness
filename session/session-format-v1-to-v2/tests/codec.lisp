;;;; codec.lisp --- the released-v2 physical codec cases
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/tests/codec.spec.ts.
;;;;
;;;; One case the original writes is not ported.  The recoverable-tail case
;;;; proves the scanner rewraps a failure that is not a SessionFormatError using
;;;; two `Proxy' rows whose `ownKeys' traps raise a thrown Error and a thrown
;;;; primitive; Common Lisp has no proxy to build those rows with, so only the
;;;; `null' row of that case is ported and the rewrapping branch stays
;;;; unexercised.  That is recorded in `suite.lisp' as well.

(in-package #:eikonal.harness.session.session-format-v1-to-v2/tests)

(in-suite v1-to-v2-suite)

(defun physical-header-with (key value)
  "MINIMAL-PHYSICAL-HEADER with KEY set to VALUE."
  (let ((copy (copy-list minimal-physical-header)))
    (setf (getf copy key) value)
    copy))

(defun plist-remove (plist key)
  "PLIST with the KEY pair removed, for building malformed headers."
  (loop for (k v) on plist by #'cddr
        unless (eq k key) append (list k v)))

(defun event-with (event key value)
  "EVENT with KEY set to VALUE, for building malformed rows."
  (let ((copy (copy-list event)))
    (setf (getf copy key) value)
    copy))

(defun turn-end-row (seq)
  "One ordinary `turn/end' physical row."
  (list :type :turn/end :seq seq :time 1 :data (list :turn 1 :reason (list :kind :completed))))

;;; ---------------------------------------------------------------------------
;;; Headers
;;; ---------------------------------------------------------------------------

(test v2-codec-round-trips-the-minimal-and-complete-optional-header-images
  (is (eql (session-format-codec-version released-v2-session-format-codec) 2))
  (is (same (funcall (session-format-codec-decode-header released-v2-session-format-codec)
                     minimal-physical-header)
            minimal-logical-header))
  (is (same (funcall (session-format-codec-decode-header released-v2-session-format-codec)
                     full-physical-header)
            '(:version 2 :id "codec" :created-at 1 :cwd "/work" :parent-session "parent"
              :is-seeded nil :origin :subagent :delegation-depth 0 :agent-preset "default")))
  (let ((encoded (encode-v2 (codec-artifact #()))))
    (is (same (getf encoded :header) minimal-physical-header))
    (is (same (getf encoded :rows) #())))
  (let ((complete (codec-artifact
                   #()
                   '(:version 2 :id "codec" :created-at 1 :cwd "/work" :parent-session "parent"
                     :is-seeded nil :origin :subagent :delegation-depth 0 :agent-preset "default"))))
    (is (same (getf (encode-v2 complete) :header) full-physical-header)))
  (is (signalled-with
       "unseeded"
       (lambda ()
         (funcall (session-format-current-encoder-encode-header released-v2-session-format-encoder)
                  minimal-logical-header 1)))))

(test v2-codec-refuses-malformed-physical-headers
  (flet ((reject (header fragment)
           (is (signalled-with
                fragment
                (lambda ()
                  (funcall (session-format-codec-decode-header released-v2-session-format-codec)
                           header))))))
    (reject nil "must be an object")
    (reject #() "must be an object")
    (reject "session" "must be an object")
    (reject (plist-remove minimal-physical-header :id) "lacks id")
    (reject (physical-header-with :seed-length 0) "unexpected field seedLength")
    (reject (physical-header-with :type :other) "expected released v2")
    (reject (physical-header-with :version 1) "expected released v2")
    (reject (physical-header-with :id 1) "id must be a string")
    (reject (physical-header-with :created-at -1) "createdAt")
    (reject (physical-header-with :delegation-depth -1) "delegationDepth")
    (reject (physical-header-with :is-seeded 0) "isSeeded must be boolean")
    (reject (physical-header-with :cwd 1) "cwd must be a string")
    (reject (physical-header-with :cwd "relative") "cwd must be absolute")
    (reject (physical-header-with :parent-session 1) "parentSession must be a string")
    (reject (physical-header-with :agent-preset 1) "agentPreset must be a string")
    (reject (physical-header-with :origin :user) "origin must be \"subagent\"")))

;;; ---------------------------------------------------------------------------
;;; Rows
;;; ---------------------------------------------------------------------------

(test v2-codec-stores-one-event-per-row-and-compacts-source-references
  (let* ((source (codec-artifact (vector (feedback 0)
                                         (user-message 1 (vector 0))
                                         (user-message 2 (vector 0 1))
                                         (user-message 3 (vector 0 1 2)))))
         (encoded (encode-v2 source)))
    (is (same (map 'vector (lambda (row) (getf row :source-event-seqs)) (getf encoded :rows))
              (vector nil (vector 0) (vector 0 1) (vector (vector 0 2)))))
    (is (same (decode-v2 (getf encoded :header) (getf encoded :rows)) source))))

(test v2-codec-keeps-non-monotonic-references-scalar-only
  (let* ((source-event-seqs (vector 4 5 1 2 3))
         (source (codec-artifact (concatenate 'vector
                                              (loop for seq from 0 below 6 collect (feedback seq))
                                              (vector (user-message 6 source-event-seqs)))))
         (encoded (encode-v2 source))
         (stored (getf (aref (getf encoded :rows) 6) :source-event-seqs)))
    (is (same stored source-event-seqs))
    (is (same (eikonal.harness.native.session:decode-seq-ranges stored 6) source-event-seqs))
    (is (same (decode-v2 (getf encoded :header) (getf encoded :rows)) source))))

(test v2-codec-is-vocabulary-neutral-for-growth-and-a-future-freeze
  (let* ((source (codec-artifact
                  (vector (list :type :external/required :seq 0 :time 1
                                :data (list :retained t))
                          (list :type :external/ignorable :seq 1 :time 2
                                :data (list :retained t) :ignorable t)
                          (list :type :turn/start :seq 2 :time 3
                                :data (list :turn 1 :post-release-member t)))))
         (encoded (encode-v2 source)))
    (is (same (decode-v2 (getf encoded :header) (getf encoded :rows)) source))))

(test v2-codec-expands-mixed-stored-ranges-and-preserves-unrelated-rows
  (let* ((rows (concatenate 'vector
                            (loop for seq from 0 below 5 collect (feedback seq))
                            (vector (let ((event (user-message 5)))
                                      (setf (getf event :source-event-seqs)
                                            (vector (vector 0 2) 4))
                                      event))))
         (decoded (decode-v2 minimal-physical-header rows)))
    (is (same (aref (getf decoded :events) 0) (feedback 0)))
    (is (same (getf (aref (getf decoded :events) 5) :source-event-seqs) (vector 0 1 2 4))))
  (let* ((rows (vector (feedback 0)
                       (feedback 1)
                       (let ((event (user-message 2)))
                         (setf (getf event :source-event-seqs) (vector 1 0))
                         event)))
         (decoded (decode-v2 minimal-physical-header rows)))
    (is (same (getf (aref (getf decoded :events) 2) :source-event-seqs) (vector 1 0)))))

(test v2-codec-refuses-malformed-stored-source-event-ranges
  (flet ((reject (source-event-seqs fragment)
           (let* ((rows (concatenate 'vector
                                     (loop for seq from 0 below 4 collect (feedback seq))
                                     (vector (let ((event (user-message 4)))
                                               (setf (getf event :source-event-seqs)
                                                     source-event-seqs)
                                               event)))))
             (is (signalled-with
                  fragment
                  (lambda () (decode-v2 minimal-physical-header rows)))))))
    (reject "bad" "must be an array")
    (reject (vector -1) "sourceEventSeqs member")
    (reject (vector (vector 0)) "must be a [start, end] pair")
    (reject (vector (vector -1 0)) "range start")
    (reject (vector (vector 0 -1)) "range end")
    (reject (vector (vector 2 1)) "range exceeds")
    (reject (vector (vector 0 4)) "range exceeds")
    (reject (vector 0 1 2 (vector 0 1)) "range exceeds")
    (reject (vector 4) "unique earlier")
    (reject (vector 0 0) "unique earlier")
    (reject (vector (vector 0 1) 1) "unique earlier")
    (reject (vector 3 (vector 0 2)) "strictly increasing")))

(test v2-codec-contains-recoverable-row-failures-in-a-tail
  (is (same (getf (decode-v2 minimal-physical-header (list (feedback 0) nil) :recoverable) :events)
            (vector (feedback 0))))
  (is (same (getf (decode-v2 minimal-physical-header (list nil #() (feedback 0)) :recoverable) :events)
            #())))

(test v2-codec-refuses-malformed-strict-rows-gaps-and-terminal-tails
  (is (signalled-with "row 0" (lambda () (decode-v2 minimal-physical-header (list nil)))))
  (is (signalled-with "seq gap" (lambda () (decode-v2 minimal-physical-header (list (feedback 1))))))
  (is (signalled-with "seq gap"
                      (lambda () (decode-v2 minimal-physical-header (list (turn-end-row 1)) :recoverable))))
  (is (signalled-with "row 0"
                      (lambda () (decode-v2 minimal-physical-header
                                            (list nil (turn-end-row 0)) :recoverable))))
  (is (signalled-with "unexpected field extra"
                      (lambda () (decode-v2 minimal-physical-header
                                            (list (event-with (feedback 0) :extra t))))))
  (is (signalled-with "lacks required field data"
                      (lambda () (decode-v2 minimal-physical-header
                                            (list (list :type :feedback/record :seq 0 :time 1))))))
  (is (signalled-with "type must be a string"
                      (lambda () (decode-v2 minimal-physical-header
                                            (list (event-with (feedback 0) :type 1))))))
  (is (signalled-with "ignorable must be true"
                      (lambda () (decode-v2 minimal-physical-header
                                            (list (event-with (feedback 0) :ignorable nil)))))))

(test v2-codec-keeps-the-prefix-before-a-recoverable-non-terminal-gap
  (is (same (getf (decode-v2 minimal-physical-header
                             (list (feedback 0) (feedback 3) (feedback 1)) :recoverable)
                  :events)
            (vector (feedback 0)))))

(test v2-codec-derives-the-last-tagged-seed-marker-and-rejects-lineage
  (let ((seeded-header (physical-header-with :id "seeded")))
    (setf (getf seeded-header :is-seeded) t)
    (let ((markers (vector (list :type :session/end-seed :seq 0 :time 1 :data (list :inherited t))
                           (list :type :session/end-seed :seq 1 :time 2 :data +empty-object+)
                           (list :type :session/end-seed :seq 2 :time 3 :data (list :inherited t)))))
      (is (eql (getf (decode-v2 seeded-header markers) :inherited-event-count) 2))
      (is (eql (getf (decode-v2 seeded-header (list (aref markers 0))) :inherited-event-count) 0))
      (is (signalled-with "lacks an inherited end-seed marker"
                          (lambda () (decode-v2 seeded-header #()))))
      (is (signalled-with "unseeded Session contains an inherited end-seed marker"
                          (lambda () (decode-v2 minimal-physical-header (list (aref markers 0))))))
      (is (signalled-with "must be an object"
                          (lambda ()
                            (decode-v2 seeded-header
                                       (list (list :type :session/end-seed :seq 0 :time 1 :data 'null)))))))))
