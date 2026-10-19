;;;; buffer.lisp --- a growable octet buffer for stream framing
;;;;
;;;; Both framers in the port (the LSP base protocol's `Content-Length' and the Node PTC control
;;;; channel's big-endian length) accumulate bytes from a stream, read a header, then take a body.
;;;; Each used to grow its buffer one octet at a time, which is a function call and a bounds check
;;;; per byte on the hottest path a decoder has.  This is the one place that grows by copying.
;;;;
;;;; Differences from the original: none — neither upstream package has a counterpart module.  The
;;;; upstream framers concatenate Node Buffers, which allocate a fresh buffer per append; this keeps
;;;; one adjustable vector and copies into it, so a chunk costs one `replace' rather than a new
;;;; allocation plus two copies.

(in-package #:eikonal.harness.util.buffer)

(defun make-byte-buffer (&key (capacity 0))
  "An empty octet buffer that can grow to CAPACITY without reallocating."
  (make-array capacity
              :element-type '(unsigned-byte 8)
              :adjustable t
              :fill-pointer 0))

(defun byte-buffer-p (value)
  "Whether VALUE is a byte buffer this module made."
  (and (arrayp value)
       (equal (array-element-type value) '(unsigned-byte 8))
       (array-has-fill-pointer-p value)))

(defun buffer-length (buffer)
  "How many octets BUFFER holds."
  (fill-pointer buffer))

(defun buffer-append (buffer octets)
  "OCTETS appended to BUFFER, answering BUFFER.

The whole chunk is copied with one `replace': the vector grows once to fit it, instead of growing
and bounds-checking per octet."
  (let ((length (fill-pointer buffer))
        (count (length octets)))
    (when (zerop count)
      (return-from buffer-append buffer))
    (let ((needed (+ length count)))
      (when (> needed (array-dimension buffer 0))
        ;; Grow by at least double, so a stream of small chunks is amortized linear.
        (adjust-array buffer (max needed (* 2 (array-dimension buffer 0)))))
      ;; The fill pointer moves FIRST: an adjustable array's sequence length is its fill pointer,
      ;; so `replace' would refuse to copy past it (start1 at 0 with a length-0 target copies
      ;; nothing).
      (setf (fill-pointer buffer) needed)
      (replace buffer octets :start1 length)
      buffer)))

(defun buffer-drop-prefix (buffer count)
  "Drop the first COUNT octets of BUFFER, answering BUFFER.

The tail is copied **before** the fill pointer shrinks: an adjustable array's sequence length *is*
its fill pointer, so shrinking first would make the source range out of bounds — the exact mistake
both framers made by hand before this module existed."
  (let ((length (fill-pointer buffer)))
    (when (>= count length)
      (setf (fill-pointer buffer) 0)
      (return-from buffer-drop-prefix buffer))
    (when (plusp count)
      (replace buffer buffer :start1 0 :start2 count :end2 length)
      (setf (fill-pointer buffer) (- length count)))
    buffer))

(defun buffer-contents (buffer &key (start 0) (end nil))
  "A fresh simple vector holding BUFFER's octets from START to END."
  (let ((end (or end (fill-pointer buffer))))
    (subseq buffer start end)))

(defun buffer-aref (buffer index)
  "The octet at INDEX."
  (aref buffer index))

(defun buffer-find-sequence (buffer needle &key (start 0))
  "The first index of NEEDLE in BUFFER at or after START, or NIL.

A linear scan: the needles here are two to four octets (a header terminator or a length preamble),
so a search structure would cost more than it saves."
  (let ((limit (- (fill-pointer buffer) (length needle))))
    (when (minusp limit)
      (return-from buffer-find-sequence nil))
    (loop for index from start to limit
          when (loop for offset from 0 below (length needle)
                     always (= (aref buffer (+ index offset)) (aref needle offset)))
            do (return index)
          finally (return nil))))
