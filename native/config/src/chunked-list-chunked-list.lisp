;;;; chunked-list.lisp --- persistent append-only lists with bounded copying
;;;;
;;;; Port of packages/util/chunked-list/src/index.ts.
;;;;
;;;; A list is a chain of chunks, newest first, each holding at most
;;;; +CHUNK-CAPACITY+ values in insertion order.  Appending copies at most one
;;;; chunk and shares every older one, so a caller that keeps an earlier list
;;;; keeps its values and its cost, however many times the head moves on.
;;;
;;;; A node is a plist, `(:values #(...) :previous ...)`, which is the same shape
;;;; a checkpoint holds.  The original gets that for free -- its nodes are plain
;;;; objects and a JSON round trip is transparent -- and a struct here would need
;;;; a converter on the way back from a checkpoint, which is the one direction a
;;;; caller always takes.  The price is that a node is as mutable as the object
;;;; it stands for, so immutability stays a caller contract; what the structure
;;;; is for, sharing an untouched chain, is unaffected and is what the tests pin.
;;;
;;;; The original's `undefined` head is NIL here, and its `previous` property
;;;; that is sometimes absent is a missing key: nothing reads that distinction,
;;;; but it is preserved anyway, so a validated checkpoint keeps the shape it was
;;;; written with.
;;;
;;;; The checkpoint schema is a NATIVE CONFIG schema, the port's counterpart of
;;;; the zod schema the original builds.  One difference is worth knowing: the
;;;; original's `.strict()` *refuses* a chunk carrying an undeclared key, while
;;;; the native schema system reads STRICT as "do not merge undeclared keys" and
;;;; therefore drops them.  Refusing them is not expressible in a schema here,
;;;; so the checkpoint a caller reads back may hold fewer keys than the one it
;;;; was handed; the tests pin that rather than pretend otherwise.

(in-package #:eikonal.harness.util.chunked-list)

;;; ---------------------------------------------------------------------------
;;; The list
;;; ---------------------------------------------------------------------------

(defconstant +chunk-capacity+ 64
  "Values one chunk holds before the next append starts a new one.")

(defun chunked-list-values (list)
  "The newest chunk's values, in insertion order."
  (getf list :values))

(defun chunked-list-previous (list)
  "The older chunks, or NIL when LIST is the oldest one."
  (getf list :previous))

(defun append-chunked-list (head value)
  "Return HEAD with VALUE appended, sharing HEAD's older chunks.

At most one chunk is copied.  A full newest chunk starts a new one and becomes
HEAD's previous, so HEAD itself is never written to.  VALUE is retained by
reference, as are all the values HEAD already holds."
  (let ((values (chunked-list-values head)))
    (if (or (null head) (= (length values) +chunk-capacity+))
        (if (null head)
            (list :values (vector value))
            (list :values (vector value) :previous head))
        (let ((grown (concatenate 'vector values (vector value)))
              (previous (chunked-list-previous head)))
          ;; An absent previous stays absent rather than becoming an explicit
          ;; NIL, which is how the original's conditional spread reads.
          (if (null previous)
              (list :values grown)
              (list :values grown :previous previous))))))

(defun iterate-chunked-list (head function)
  "Call FUNCTION on every value in HEAD, oldest first.

The original returns a generator; a callback is the same traversal without one.
Scratch space is the chunk chain, so O(N / 64) cells for N values, and a value
appended to HEAD while iterating is not visited, because the chain was read
before the first call.  Returns no values."
  (let ((chunks '()))
    ;; The chain is walked newest first and PUSHed, which reverses it, so the
    ;; oldest chunk is already first by the time it is walked.
    (loop for chunk = head then (chunked-list-previous chunk)
          while chunk do (push chunk chunks))
    (dolist (chunk chunks)
      (loop for value across (chunked-list-values chunk)
            do (funcall function value))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The checkpoint schema
;;; ---------------------------------------------------------------------------

(defun chunked-list-schema (value-schema)
  "Return a schema accepting a nonempty chunk chain whose values VALUE-SCHEMA accepts.

Every chunk must hold between 1 and +CHUNK-CAPACITY+ values, and the chain is
validated recursively.  An empty chunk is refused rather than read as an empty
list: the empty list is NIL, so a chunk holding nothing is a checkpoint no
append could have produced.

VALUE-SCHEMA is a native config schema, which the original's zod schema stands
in for.  The result is callable as (FUNCALL SCHEMA DATA).  A caller reading a
checkpoint passes STRICT to SCHEMA-RESOLVE, which keeps the read-back chunk to
the two declared keys; the original refuses an undeclared key instead, and the
native schema system has no way to say that."
  (let ((values (schema-min
                 (schema-max (schema-array value-schema) +chunk-capacity+)
                 1)))
    (labels ((chunk-schema ()
               ;; A fresh object schema per level.  Its PREVIOUS is a lazy one
               ;; level down and a NIL alternative, because an absent PREVIOUS
               ;; reads as NIL: without the union, the lazy would hand NIL to
               ;; the object, which reads it as an empty chunk and refuses it
               ;; for holding no values.
               ;;
               ;; Building a fresh node rather than pointing one schema at
               ;; itself keeps the schema graph acyclic.  The native renderer
               ;; walks a recursive object and union without a depth guard, and
               ;; the union calls it when every member refuses, so a self-cycle
               ;; here would turn an ordinary invalid checkpoint into a stack
               ;; overflow while the failure is being reported.
               (schema-object
                (list :values values
                      :previous (schema-union
                                 (list (schema-const nil)
                                       (schema-lazy #'chunk-schema)))))))
      (chunk-schema))))
