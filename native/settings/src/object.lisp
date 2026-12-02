;;;; object.lisp --- the object model the JavaScript runtime supplied
;;;;
;;;; There is no upstream file to port.  `isPlainObject`, `structuredClone`,
;;;; `deepFreeze`, `Object.entries`, and object spread are part of the JavaScript
;;;; runtime, and the settings seam uses all of them: a section is a plain
;;;; object, a write is a detached JSON-shaped clone of one, a resolution layers
;;;; one over another, and a path op edits one leaf of one.
;;;;
;;;; The model here is EIKONAL.HARNESS.UTIL.JSON's, and it is the one place this package
;;;; differs from the retired schema library in a way a reader has to know about.
;;;;
;;;;   object        a plist, or +EMPTY-OBJECT+ for the empty one
;;;;   false         NIL
;;;;   null          the symbol `NULL'
;;;;   array         a general vector
;;;;
;;;; The empty object is a keyword rather than NIL on purpose, and the reason is
;;;; the seam's own semantics.  `mergeLayers` merges two objects and lets every
;;;; other value — `null` and `false` included — replace the lower layer
;;;; wholesale, so a patch of `{ theme: null }` must erase the layer below it
;;;; while `{ theme: {} }` must not.  A NIL that spelled the empty object as
;;;; well as false could not tell those apart, and the failure would be silent:
;;;; the write would resolve to the value it was supposed to replace.
;;;;
;;;; The native schema spells both the empty object and null NIL, because there an
;;;; omitted value and an empty one both arrive as nothing.  The two spellings
;;;; meet at exactly one place, `SCHEMA-INPUT`, which converts on the way in.
;;;; Nothing converts on the way out: a resolved value is the schema's own
;;;; output, so an empty object inside one is NIL, while the document and the
;;;; descriptor's raw layers use +EMPTY-OBJECT+ and the symbol `NULL'.  Each is
;;;; faithful to the producer it came from.
;;;;
;;;; Two further differences from the runtime's helpers:
;;;;
;;;;   A write input cannot state `undefined`
;;;;     `cloneJsonShaped` skips an object entry whose value is `undefined`, which
;;;;     is how a sparse patch avoids erasing a key.  There is no such value here,
;;;;     so there is nothing to skip: a patch entry is always present and always
;;;;     means what it says, and a key that should not be touched is left out.
;;;;
;;;;   A refusal names the type it found
;;;;     `describeRejected` renders `typeof` or a constructor name.  The labels
;;;;     below name the Common Lisp type instead, so a caller reading
;;;;     "found a ratio at $.value" is told what to change.

(in-package #:eikonal.harness.native.settings)

;;; ---------------------------------------------------------------------------
;;; Objects
;;; ---------------------------------------------------------------------------

(defun object-p (value)
  "Whether VALUE is an object of this port's model.

A plist or +EMPTY-OBJECT+; NIL is JSON false, the symbol `NULL' is JSON null,
and a vector is an array, none of which is an object.  EIKONAL.HARNESS.UTIL.JSON's own
reader, reached through the package rather than copied, so the two packages
cannot drift."
  (json-object-p value))

(defun object-entries (object)
  "OBJECT's entries as a plist, or NIL for the empty object."
  (if (eq object +empty-object+) '() object))

(defun object-field (object key)
  "Return two values: the value KEY holds in OBJECT, and whether OBJECT states one.

Keys are compared with EQUAL, because a plist key is a symbol or a string and the
document's own keys are namespace names."
  (json-object-field (object-entries object) key))

(defun object-set (object key value)
  "OBJECT with KEY bound to VALUE, as a fresh object."
  (let ((entries (copy-list (object-entries object))))
    (let ((tail (member key entries :test #'equal)))
      (if tail
          (progn (setf (second tail) value) entries)
          (append entries (list key value))))))

(defun object-remove (object key)
  "OBJECT without KEY, as a fresh object."
  (let ((kept (loop for (entry-key entry-value) on (object-entries object) by #'cddr
                    unless (equal entry-key key)
                      append (list entry-key entry-value))))
    (if kept kept +empty-object+)))

(defun object-copy (object)
  "A shallow copy of OBJECT, still an object."
  (let ((entries (copy-list (object-entries object))))
    (if entries entries +empty-object+)))

;;; ---------------------------------------------------------------------------
;;; Layering
;;; ---------------------------------------------------------------------------

(defun merge-layers (under over)
  "Layer OVER onto UNDER: objects merge recursively, every other value replaces.

Arrays included, so a stored list replaces the layer below rather than appending
to it.  JSON null (the symbol `NULL') and JSON false (NIL) are not objects and
therefore replace UNDER; an empty object is +EMPTY-OBJECT+ and merges, which is
the whole reason the two are different values here.

The original's third case — `over` is `undefined`, so UNDER stands alone — is
answered before calling rather than here, because a plist cannot state an absent
value.  A caller holding an absent layer answers it first: see
RESOLVE-REGISTRATION, where an absent section means the composition base is the
whole candidate."
  (if (and (object-p under) (object-p over))
      (let ((merged (copy-list (object-entries under)))
            (extra '()))
        (loop for (key value) on (object-entries over) by #'cddr
              ;; Both lists are consulted, so a key OVER repeats is merged into
              ;; the same pair, as it was when a new key was appended onto the
              ;; growing MERGED and the next lookup found it there.  MERGED's
              ;; spine is a plist tail; EXTRA holds pairs, so the two are updated
              ;; and finally flattened differently.
              do (let ((in-merged (member key merged :test #'equal))
                       (in-extra (assoc key extra :test #'equal)))
                   (cond (in-merged
                          (setf (second in-merged)
                                (merge-layers (second in-merged) value)))
                         (in-extra
                          (setf (cdr in-extra)
                                (merge-layers (cdr in-extra) value)))
                         (t
                          ;; PREPENDED and reversed at the end, so the spine is
                          ;; consed once per new key rather than copied once per
                          ;; key.
                          (setf extra (cons (cons key value) extra))))))
        (setf merged (nconc merged
                            (loop for (key . value) in (nreverse extra)
                                  append (list key value))))
        (if merged merged +empty-object+))
      over))

;;; ---------------------------------------------------------------------------
;;; The seam between the two object models
;;; ---------------------------------------------------------------------------

(defun schema-input (value)
  "VALUE as the native schema reads it, where null and the empty object are both NIL.

This is the one place the two spellings meet; see the file header.  The native schema
spells JSON null and the empty object NIL alike, so the symbol `NULL' and
+EMPTY-OBJECT+ are converted here; NIL is already the JSON false both models
spell false with.  Plists and arrays are rebuilt so nothing below shares
structure with the caller's value, and a vector with a declared element type is
left alone — binary data is not an array here, and the schema is what refuses
it."
  (cond ((eq value +empty-object+) nil)
        ((json-null-p value) nil)
        ((consp value)
         (loop for (key item) on value by #'cddr
               append (list key (schema-input item))))
        ((and (vectorp value) (eq (array-element-type value) t))
         (map 'vector #'schema-input value))
        (t value)))

;;; ---------------------------------------------------------------------------
;;; A write input
;;; ---------------------------------------------------------------------------

(defun finite-float-p (value)
  "Whether VALUE is a float JSON carries without loss."
  (not (or (sb-ext:float-infinity-p value) (sb-ext:float-nan-p value))))

(defun path-key (key)
  "KEY as the `$`-rooted path of a diagnostic spells it.

A keyword is downcased, which is how the JSON writer spells a symbol key, so the
path names the field the way the stored document spells it."
  (cond ((stringp key) key)
        ((keywordp key) (string-downcase (symbol-name key)))
        (t (princ-to-string key))))

(defun describe-rejected (value)
  "A human label for VALUE, which lossless JSON cannot represent.

Only refused values reach this, so a float here is by definition not finite."
  (cond ((symbolp value) "a symbol")
        ((functionp value) "a function")
        ((characterp value) "a character")
        ((floatp value) "a non-finite number")
        ((rationalp value) "a ratio")
        ((complexp value) "a complex")
        ((consp value) "a non-plain list")
        ((vectorp value) "a non-plain object")
        ((hash-table-p value) "a hash table")
        ((typep value 'standard-object)
         (format nil "a ~(~a~)" (class-name (class-of value))))
        (t "a non-plain object")))

(defun snapshot-input (value reject)
  "Return a detached JSON-compatible copy of VALUE.

REJECT is called with a label and a `$`-rooted path when VALUE holds something
lossless JSON cannot represent.  One walk both detaches and validates, because
`structuredClone` alone would admit a ratio, an infinity, a byte vector, or a
cycle that a JSON document then distorts on the reload round-trip.

A container is registered while it is being walked and dropped on the way out, so
one object referenced twice without a cycle passes where a cycle is refused."
  (let ((visiting (make-hash-table :test #'eq)))
    (labels ((walk (value path)
               (cond ((null value) nil)
                     ((eq value t) t)
                     ((json-null-p value) 'null)
                     ((eq value +empty-object+) +empty-object+)
                     ((keywordp value) value)
                     ((stringp value) (copy-seq value))
                     ((integerp value) value)
                     ((floatp value)
                      (if (finite-float-p value)
                          value
                          (funcall reject "a non-finite number" path)))
                     ((and (vectorp value) (eq (array-element-type value) t))
                      (when (gethash value visiting)
                        (funcall reject "a circular reference" path))
                      (setf (gethash value visiting) t)
                      (let ((result (make-array (length value))))
                        (loop for index from 0 below (length value)
                              do (setf (aref result index)
                                       (walk (aref value index)
                                             (format nil "~a[~d]" path index))))
                        (remhash value visiting)
                        result))
                     ((consp value)
                      (when (gethash value visiting)
                        (funcall reject "a circular reference" path))
                      (setf (gethash value visiting) t)
                      (let ((result '()))
                        ;; PREPENDED and reversed at the end, so the spine is
                        ;; consed once per entry rather than copied once per entry.
                        (loop for (key item) on value by #'cddr
                              do (unless (or (symbolp key) (stringp key))
                                   (funcall reject
                                            (format nil "~s cannot be an object key" key)
                                            path))
                                 (setf result
                                       (revappend
                                        (list key
                                              (walk item
                                                    (format nil "~a.~a"
                                                            path (path-key key))))
                                        result)))
                        (remhash value visiting)
                        (nreverse result)))
                     (t (funcall reject (describe-rejected value) path)))))
      (walk value "$"))))

;;; ---------------------------------------------------------------------------
;;; Path-addressed edits
;;; ---------------------------------------------------------------------------

(defun apply-path-op-at (section kind value path)
  "Apply one edit of KIND at PATH to a detached SECTION, returning the next section.

The empty path addresses the section itself.  Setting through an absent path
creates the intermediate objects it needs; unsetting through one is already
satisfied and leaves SECTION alone."
  (let ((head (and (plusp (length path)) (aref path 0)))
        (rest (if (plusp (length path)) (subseq path 1) #())))
    (cond
      ((null head)
       (if (eq kind :unset)
           +empty-object+
           (progn
             (unless (object-p value)
               (error 'section-root-shape-error))
             (object-copy value))))
      ((zerop (length rest))
       (if (eq kind :set)
           (object-set section head value)
           (object-remove section head)))
      (t
       (let ((child (object-field section head)))
         (if (object-p child)
             (object-set section head (apply-path-op-at child kind value rest))
             (if (eq kind :unset)
                 section
                 (object-set section head
                             (apply-path-op-at +empty-object+ :set value rest)))))))))

(defun apply-path-op (section op)
  "Apply OP to a detached SECTION and return the next section."
  (apply-path-op-at section
                    (settings-path-op-kind op)
                    (settings-path-op-value op)
                    (settings-path-op-path op)))
