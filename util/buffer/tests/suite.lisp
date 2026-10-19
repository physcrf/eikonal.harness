;;;; suite.lisp --- appending, dropping, and searching

(in-package #:eikonal.harness.util.buffer/tests)

(def-suite buffer-suite :description "The shared octet buffer.")

(in-suite buffer-suite)

(defun octets (&rest values)
  (make-array (length values) :element-type '(unsigned-byte 8) :initial-contents values))

;;; ---------------------------------------------------------------------------
;;; Appending
;;;

(test an-empty-append-changes-nothing
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets))
    (is (zerop (buffer-length buffer)))))

(test appends-concatenate-in-order
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 1 2))
    (buffer-append buffer (octets 3))
    (buffer-append buffer (octets 4 5 6))
    (is (= 6 (buffer-length buffer)))
    (is (equalp (octets 1 2 3 4 5 6) (buffer-contents buffer)))))

(test a-buffer-grows-past-its-initial-capacity
  ;; The vector doubles when it must, so many small appends stay amortized linear.
  (let ((buffer (make-byte-buffer :capacity 2)))
    (dotimes (index 100)
      (buffer-append buffer (octets (mod index 256))))
    (is (= 100 (buffer-length buffer)))
    (is (= 99 (buffer-aref buffer 99)))))

;;; ---------------------------------------------------------------------------
;;; Dropping
;;;

(test dropping-a-prefix-keeps-the-tail
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 1 2 3 4 5))
    (buffer-drop-prefix buffer 2)
    (is (equalp (octets 3 4 5) (buffer-contents buffer))))
  ;; Dropping everything empties it; dropping more empties it too.
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 1 2))
    (buffer-drop-prefix buffer 2)
    (is (zerop (buffer-length buffer)))
    (buffer-append buffer (octets 7))
    (buffer-drop-prefix buffer 9)
    (is (zerop (buffer-length buffer)))))

(test dropping-zero-is-a-no-op
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 1 2 3))
    (buffer-drop-prefix buffer 0)
    (is (equalp (octets 1 2 3) (buffer-contents buffer)))))

;;; ---------------------------------------------------------------------------
;;; Searching
;;;

(test a-sequence-is-found-at-its-first-index
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 13 10 13 10 65 13 10 13 10))
    (is (= 0 (buffer-find-sequence buffer (octets 13 10 13 10))))
    ;; From an offset, the second occurrence is found.
    (is (= 5 (buffer-find-sequence buffer (octets 13 10 13 10) :start 1)))
    ;; A one-octet needle.
    (is (= 4 (buffer-find-sequence buffer (octets 65))))))

(test an-absent-sequence-answers-nil
  (let ((buffer (make-byte-buffer)))
    (buffer-append buffer (octets 1 2 3))
    (is (null (buffer-find-sequence buffer (octets 9))))
    ;; A needle longer than the buffer cannot be present.
    (is (null (buffer-find-sequence buffer (octets 1 2 3 4))))))

(eikonal.harness.util.test-support:define-test-runner run-tests buffer-suite "Harness octet buffer Common Lisp port")
