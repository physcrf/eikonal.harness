;;;; chunked-list.lisp --- persistent chains, traversal, and checkpoint validation

(in-package #:eikonal.harness.util.chunked-list/tests)

(in-suite chunked-list-suite)

(defun values-of (head)
  "Every value in HEAD, oldest first, as a list."
  (let ((seen '()))
    (iterate-chunked-list head (lambda (value) (push value seen)))
    (nreverse seen)))

(defun chain-length (head)
  "How many chunks HEAD's chain holds."
  (loop for chunk = head then (chunked-list-previous chunk)
        while chunk count 1))

;;; ---------------------------------------------------------------------------
;;; Traversal and sharing
;;; ---------------------------------------------------------------------------

(test the-empty-list-visits-nothing-and-a-nil-value-is-retained
  (is (null (values-of nil)))
  ;; NIL is both the empty list and a legal stored value, so the two are told
  ;; apart by the chunk that holds it rather than by the value.
  (let ((head (append-chunked-list nil nil)))
    (is (equal '(nil) (values-of head)))
    (is (= 1 (length (chunked-list-values head))))
    (is (null (chunked-list-previous head)))))

(test every-prefix-survives-rollovers-and-divergent-appends
  (let ((prefixes (make-array 200))
        (head nil))
    (loop for value from 0 below 200
          do (setf head (append-chunked-list head value))
             (setf (aref prefixes value) head))
    ;; every prefix still reads back as the values it was built from
    (loop for index from 0 below 200
          do (is (equal (loop for value from 0 to index collect value)
                        (values-of (aref prefixes index)))))
    ;; the 65th value starts a new chunk, and the 66th shares the same older
    ;; chain rather than growing it
    (is (eq (aref prefixes 63) (chunked-list-previous (aref prefixes 64))))
    (is (eq (aref prefixes 63) (chunked-list-previous (aref prefixes 65))))
    ;; appending to a shared prefix leaves the prefix it shares with alone
    (is (equal (append (loop for value from 0 to 64 collect value) '(-1))
               (values-of (append-chunked-list (aref prefixes 64) -1))))
    (is (equal (loop for value from 0 to 65 collect value)
               (values-of (aref prefixes 65))))
    ;; the chunk that rolled over is full, and only then is a new one started
    (is (= +chunk-capacity+ (length (chunked-list-values (aref prefixes 63)))))))

(test a-stored-value-is-retained-by-reference
  (let ((value (list :id "first")))
    (is (eq value (first (values-of (append-chunked-list nil value)))))))

;;; ---------------------------------------------------------------------------
;;; Checkpoints
;;; ---------------------------------------------------------------------------

(defun read-checkpoint (schema data)
  "DATA validated and read back the way a boot reads a checkpoint.

STRICT keeps the read-back chunk to the declared keys, which is as close to the
original's `.strict()` as this port's schemastery comes: the original refuses an
undeclared key, this one leaves it out of what it returns."
  (schemastery:schema-resolve data schema nil t))

(test a-checkpoint-validated-after-every-append-still-reads-back
  (let ((schema (chunked-list-schema (schemastery:schema-number)))
        (head nil))
    (loop for value from 0 below 130
          do (setf head (append-chunked-list head value))
             (setf head (read-checkpoint schema head)))
    (is (equal (loop for value from 0 below 130 collect value) (values-of head)))
    ;; the chain is still a chain of chunks, not one flattened chunk
    (is (= 3 (chain-length head)))))

(test an-absent-previous-stays-absent-through-a-checkpoint
  (let ((schema (chunked-list-schema (schemastery:schema-number)))
        (head (append-chunked-list nil 1)))
    (is (null (chunked-list-previous head)))
    (let ((read-back (read-checkpoint schema head)))
      (is (null (chunked-list-previous read-back)))
      ;; and appending to it still works, so the read-back value is a list
      (is (equal '(1 2) (values-of (append-chunked-list read-back 2)))))))

(test an-invalid-checkpoint-is-refused
  (let ((schema (chunked-list-schema (schemastery:schema-number))))
    ;; an empty chunk is a checkpoint no append could have produced
    (signals schemastery:validation-error (read-checkpoint schema (list :values #())))
    ;; one value past the capacity
    (signals schemastery:validation-error
      (read-checkpoint schema (list :values (make-array 65 :initial-element 0))))
    ;; a value the caller's schema refuses
    (signals schemastery:validation-error (read-checkpoint schema (list :values #("invalid"))))
    ;; the same three faults one chunk further back, which is what recursion is for
    (signals schemastery:validation-error
      (read-checkpoint schema (list :values #(0) :previous (list :values #()))))
    (signals schemastery:validation-error
      (read-checkpoint schema
                       (list :values #(0)
                             :previous (list :values (make-array 65 :initial-element 0)))))
    (signals schemastery:validation-error
      (read-checkpoint schema (list :values #(0) :previous (list :values #("invalid")))))
    ;; a chunk that is not a plist at all
    (signals schemastery:validation-error
      (read-checkpoint schema (list :values #(0) :previous "older")))
    ;; an undeclared key is dropped rather than refused, which is where this
    ;; port's schemastery stops short of the original's `.strict()`.  EQUALP is
    ;; what compares the chunks, because the read-back values are a fresh vector
    ;; rather than the one handed in.
    (is (equalp (list :values #(0))
                (read-checkpoint schema (list :values #(0) :extra t))))
    (is (equalp (list :values #(0) :extra t)
                (funcall schema (list :values #(0) :extra t))))))
