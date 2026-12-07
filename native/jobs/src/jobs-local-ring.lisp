;;;; ring.lisp --- the bounded output ring behind one job
;;;;
;;;; Port of `packages/jobs/jobs-local/src/ring.ts': chunks at absolute byte
;;;; offsets, head eviction that never moves an assigned offset, and
;;;; non-consuming reads from any offset.
;;;;
;;;; Differences from the original:
;;;;   Chunks are structs in a list
;;;;     `RingChunk' is an object with a cached byte length; the same four facts
;;;;     are a struct here, and the retained chunks are a simple list because a
;;;;     ring this port keeps is bounded by bytes, not by a fixed count.
;;;;   A read answers a plist
;;;;     `JobOutputRead' is `(:CHUNKS #(…) :NEXT N :LOSSY BOOL)', each chunk a
;;;;     plist of `:AT'/`:TEXT' plus the optional `:CHANNEL'/`:GAP-BEFORE'.
;;;;   The UTF-8 tail is computed from encoded octets
;;;;     `Buffer.from(text, "utf8")' is this port's encoder; the cut advances past
;;;;     continuation bytes so the surviving text never starts inside a code
;;;;     point.

(in-package #:eikonal.harness.native.jobs-local)

(defstruct (ring-chunk (:constructor %make-ring-chunk (&key at text bytes channel gap-before)))
  "One retained chunk, at its absolute byte offset."
  (at 0)
  (text "")
  (bytes 0)
  (channel nil)
  (gap-before nil))

(defstruct (output-ring (:constructor make-output-ring ()))
  "The retained tail of one job's output."
  (chunks '())
  (retained-bytes 0)
  (total 0)
  (earliest 0))

(defun utf8-tail (text max-bytes)
  "The UTF-8-safe tail of TEXT no longer than MAX-BYTES.

The byte cut advances past continuation bytes, so the surviving text never starts
inside a code point.  Answers `(:text TAIL :bytes N)'."
  (let* ((octets (string-to-octets text))
         (length (length octets))
         (start (max 0 (- length max-bytes))))
    (loop while (and (< start length)
                     (= (logand (aref octets start) #xC0) #x80))
          do (incf start))
    (let ((tail (subseq octets start)))
      (list :text (sb-ext:octets-to-string tail :external-format :utf-8)
            :bytes (length tail)))))

(defun ring-append (ring text cap &key channel gap-before)
  "Append TEXT and trim the head to CAP, answering whether anything changed.

An empty TEXT changes nothing, which is the original's `return false'."
  (when (zerop (length text))
    (return-from ring-append nil))
  (let ((bytes (length (string-to-octets text))))
    (setf (output-ring-chunks ring)
          (append (output-ring-chunks ring)
                  (list (%make-ring-chunk :at (output-ring-total ring)
                                          :text text :bytes bytes
                                          :channel channel
                                          :gap-before gap-before)))
          (output-ring-total ring) (+ (output-ring-total ring) bytes)
          (output-ring-retained-bytes ring) (+ (output-ring-retained-bytes ring) bytes))
    (ring-trim ring cap)
    t))

(defun ring-trim (ring cap)
  "Drop retained head chunks until RING fits CAP.

A single oversized chunk keeps only its UTF-8-safe tail, marked as a gap."
  (loop while (and (> (output-ring-retained-bytes ring) cap)
                   (> (length (output-ring-chunks ring)) 1))
        do (let ((dropped (pop (output-ring-chunks ring))))
             (decf (output-ring-retained-bytes ring) (ring-chunk-bytes dropped))))
  (let ((single (first (output-ring-chunks ring))))
    (when (and single (> (ring-chunk-bytes single) cap))
      (let ((tail (utf8-tail (ring-chunk-text single) cap)))
        (incf (ring-chunk-at single) (- (ring-chunk-bytes single) (getf tail :bytes)))
        (setf (ring-chunk-text single) (getf tail :text)
              (ring-chunk-bytes single) (getf tail :bytes)
              (ring-chunk-gap-before single) t
              (output-ring-retained-bytes ring) (getf tail :bytes)))))
  (setf (output-ring-earliest ring)
        (if (output-ring-chunks ring)
            (ring-chunk-at (first (output-ring-chunks ring)))
            (output-ring-total ring)))
  nil)

(defun ring-read-from (ring from)
  "The retained chunks overlapping `[FROM, total)', as a read answer.

Answers `(:CHUNKS #(…) :NEXT N :LOSSY BOOL)'; a chunk that started before FROM but
still overlaps it is answered whole, and LOSSY says bytes before the chunks were
already evicted."
  (let ((chunks '()))
    (dolist (chunk (output-ring-chunks ring))
      (when (> (+ (ring-chunk-at chunk) (ring-chunk-bytes chunk)) from)
        (push (append (list :at (ring-chunk-at chunk) :text (ring-chunk-text chunk))
                      (when (ring-chunk-channel chunk)
                        (list :channel (ring-chunk-channel chunk)))
                      (when (ring-chunk-gap-before chunk)
                        (list :gap-before t)))
              chunks)))
    (list :chunks (coerce (nreverse chunks) 'vector)
          :next (output-ring-total ring)
          :lossy (< from (output-ring-earliest ring)))))
