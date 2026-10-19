;;;; references.lisp --- the V3 local-reference remap

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun at (seq type data &rest members)
  (append (list :type type :seq seq :time 1 :data data) members))

(defparameter *mapping* (vector 0 1 3 4 5)
  "Target positions for source positions 0..4 (source 2 was not emitted).")

(test answers-an-event-already-at-its-target-position-unchanged
  (let ((row (at 2 :command/done (list :source-event-seq 1))))
    (is (eq row (remap-v3-references row 2 *mapping*)))))

(test remaps-command-title-and-compaction-references
  (let* ((row (at 6 :command/done (list :source-event-seq 1)))
         (data (getf (remap-v3-references row 7 *mapping*) :data)))
    (is (eql 1 (getf data :source-event-seq)))
    (is (= 7 (getf (remap-v3-references row 7 *mapping*) :seq))))
  (let* ((row (at 6 :session/title (list :title "t" :message-seqs (vector 0 1))))
         (data (getf (remap-v3-references row 6 *mapping*) :data)))
    (is (same (vector 0 1) (getf data :message-seqs))))
  (let* ((row (at 6 :compaction/summary
                  (list :shadowed-range (list :start 1 :end 3)
                        :shadowed-seqs (vector 0 1))))
         (data (getf (remap-v3-references row 8 *mapping*) :data)))
    (is (eql 1 (getf (getf data :shadowed-range) :start)))
    (is (eql 4 (getf (getf data :shadowed-range) :end)))
    (is (same (vector 0 1) (getf data :shadowed-seqs)))))

(test remaps-image-targets-and-surface-metadata
  (let* ((row (at 6 :image/offload (list :targets (vector (list :seq 1 :ref "a")))))
         (converted (remap-v3-references row 9 *mapping*)))
    (is (eql 1 (getf (aref (getf (getf converted :data) :targets) 0) :seq))))
  (let* ((row (at 6 :tool/result
                  (list :message (list :role :tool))
                  :surface-op (list :op :replace :start-seq 1 :end-seq 3)
                  :source-event-seqs (vector 0 1)))
         (converted (remap-v3-references row 10 *mapping*)))
    (is (eql 1 (getf (getf converted :surface-op) :start-seq)))
    (is (eql 4 (getf (getf converted :surface-op) :end-seq)))
    (is (same (vector 0 1) (getf converted :source-event-seqs)))))

(test refuses-forward-and-unemitted-references
  (is (signalled-with "must name an earlier source event"
                      (lambda ()
                        (remap-v3-references
                         (at 1 :command/done (list :source-event-seq 1))
                         2 *mapping*))))
  ;; A source position the stage never emitted has no target.
  (is (signalled-with "must name an earlier source event"
                      (lambda ()
                        (remap-v3-references
                         (at 5 :session/title (list :message-seqs (vector 2)))
                         6 (vector 0 1 nil 3)))))
  (is (signalled-with "must be an array"
                      (lambda ()
                        (remap-v3-references
                         (at 5 :session/title (list :message-seqs "nope"))
                         6 *mapping*)))))
