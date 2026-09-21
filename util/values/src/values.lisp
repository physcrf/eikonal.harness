;;;; values.lisp --- lossless JSON validation, detached snapshots, comparison
;;;;
;;;; The original guards values that cross a persistence or process boundary.  A
;;;; value that survives a JSON round trip is safe to write into a session file,
;;;; and one that does not is refused rather than silently flattened.  Most of its
;;;; length goes on JavaScript runtime defences that have no counterpart here, and
;;;; naming those is most of what this port has to say.
;;;;
;;;; Dropped, with the reason.  The intrinsic-prototype probes exist to catch a
;;;; forged or cross-realm prototype; a plist and a vector have no prototype to
;;;; forge, so the whole group goes.  ENUMERABLE-STRING-KEYS refuses symbol keys
;;;; and non-enumerable ones; a plist key is a symbol or a string and is always
;;;; visible, so only the symbol-or-string rule is kept.  The array-length check
;;;; against Reflect.ownKeys refuses an array carrying extra own properties, which
;;;; a vector cannot carry.  The sparse-array check refuses holes, which a vector
;;;; cannot have.  The -0 refusal exists because JSON.stringify(-0) is "0"; a
;;;; float keeps its sign through printing here, so the sign does survive and the
;;;; case does not arise.  Reading each property exactly once is what the
;;;; original's explicit task stack buys it; there are no getters here, so the
;;;; traversal recurses instead.
;;;;
;;;; Kept, being the part with content: the type whitelist, cycle rejection, and
;;;; the detaching copy.
;;;;
;;;; One thing is added rather than translated.  A keyword IS JSON here, spelled
;;;; as its own name: `:text` denotes the string "text".  JavaScript has no symbol
;;;; value to consider, so the original never faces the question; this port does,
;;;; because every closed union tag is a keyword — `(:type :text)`, `(:kind
;;;; :model)`, `(:mode :normal)` — and a durable tagged shape has to cross this
;;;; boundary.  A keyword is the one symbol with a spelling of its own: its name
;;;; and nothing else, which is why it is admitted and every other symbol is not.
;;;; Keywords are equally the usual plist key, where the original's rule already
;;;; admits symbols for the same reason, that a plist key is always visible.
;;;;
;;;; Two exports are not ported.  DEEP-FREEZE has no counterpart, because Common
;;;; Lisp cannot make a value immutable, and an identity function named "freeze"
;;;; would promise what it cannot keep.  What its call sites are after is the
;;;; detached copy they take alongside it, which SNAPSHOT-JSON-VALUE already
;;;; returns.  WEAKMAPWITHVALUES is a weak-keyed association whose every caller
;;;; sits in the client tree, so it waits for that tree.

(in-package #:dsh.util.values)

;;; ---------------------------------------------------------------------------
;;; Unreachable variants
;;; ---------------------------------------------------------------------------

(defun assert-never (value &optional context)
  "Signal an error naming VALUE, which a closed union said could not arrive.

CONTEXT names the switch site and is left out of the message when absent.  The
original renders VALUE with JSON.stringify and falls back to String; PRIN1 is
both at once here, a value that reached this call having no JSON spelling by
definition."
  (error "unreachable variant~@[ in ~a~]: ~s" context value))

;;; ---------------------------------------------------------------------------
;;; What a JSON value is here
;;; ---------------------------------------------------------------------------

(defun %json-key-p (key)
  "Return T when KEY spells an object entry here.

The original accepts string keys only, because a JavaScript object can also
carry symbol keys that JSON would drop.  A plist key is a symbol or a string and
both are visible, so both are accepted."
  (or (symbolp key) (stringp key)))

(defun %json-number-p (value)
  "Return T when VALUE is a number JSON carries without loss.

Integers qualify, as do finite floats.  A ratio and a complex have no JSON
spelling, and an infinity or a NaN is written as null by JSON.stringify, so all
four are refused."
  (cond ((integerp value) t)
        ((floatp value) (not (or (sb-ext:float-infinity-p value)
                                 (sb-ext:float-nan-p value))))
        (t nil)))

(defun %json-array-p (value)
  "Return T when VALUE is a vector that a JSON array is spelled with.

Only a general vector qualifies.  A vector with a declared element type is how
binary data is spelled here, and the original refuses that too: a typed array is
not an Array, so it fails the original's plain-array test rather than being
written out as a list of byte values."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %json-walk (value detach ancestors)
  "Return two values: a snapshot of VALUE, and whether VALUE is lossless JSON.

ANCESTORS holds the containers on the path from the root down to VALUE, which is
what refuses a cycle while still allowing one child to be shared by two parents.
When DETACH is NIL the first value is VALUE itself, so IS-JSON-VALUE does not pay
for a copy it discards.

A container is registered on the way in and dropped on the way out, so the table
holds the path from the root rather than everything seen, and a diamond is fine
where a cycle is not.  The one place the object model leaks is the empty plist:
it is NIL, and NIL is what null is spelled with."
  (cond
    ((null value) (values nil t))
    ((eq value t) (values t t))
    ;; A keyword denotes the string its name spells; see the file header.
    ((keywordp value) (values value t))
    ((stringp value) (values (if detach (copy-seq value) value) t))
    ((numberp value) (if (%json-number-p value) (values value t) (values nil nil)))
    ((%json-array-p value)
     (if (gethash value ancestors)
         (values nil nil)
         (let ((snapshot (if detach (make-array (length value)) value))
               (ok t))
           (setf (gethash value ancestors) t)
           (loop for index from 0 below (length value)
                 while ok
                 do (multiple-value-bind (item present)
                        (%json-walk (aref value index) detach ancestors)
                      (if present
                          (when detach (setf (aref snapshot index) item))
                          (setf ok nil))))
           (remhash value ancestors)
           (values (if ok snapshot nil) ok))))
    ((consp value)
     (if (gethash value ancestors)
         (values nil nil)
         (let ((pairs '())
               (ok t))
           (setf (gethash value ancestors) t)
           (loop for (key item) on value by #'cddr
                 while ok
                 do (if (%json-key-p key)
                        (multiple-value-bind (copy present)
                            (%json-walk item detach ancestors)
                          (if present
                              (when detach (push (list key copy) pairs))
                              (setf ok nil)))
                        (setf ok nil)))
           (remhash value ancestors)
           (values (cond ((not ok) nil)
                         (detach (loop for pair in (nreverse pairs) append pair))
                         (t value))
                   ok))))
    (t (values nil nil))))

;;; ---------------------------------------------------------------------------
;;; Public predicates and the snapshot
;;; ---------------------------------------------------------------------------

(defun is-json-value (value)
  "Return T when VALUE survives a JSON round trip without loss.

NIL, T, keywords, integers, finite floats, strings, general vectors, and plists
qualify, a plist key being a symbol or a string.  Refused are a cycle, a ratio, a
complex, an infinity, a NaN, a vector with a declared element type, a list that is
not a plist, a symbol that is not a keyword, and anything else with no JSON
spelling."
  (nth-value 1 (%json-walk value nil (make-hash-table :test #'eq))))

(defun snapshot-json-value (value)
  "Return two values: a detached copy of VALUE, and whether VALUE is lossless JSON.

The copy shares no structure with VALUE, so a later write to VALUE cannot reach
it.  The second value is what tells a refused input apart from an input whose
value is null, since NIL is both.  The original answers the value or `undefined`,
and there null and undefined are two different values, so it can spend one on the
refusal."
  (%json-walk value t (make-hash-table :test #'eq)))

(deftype json-value ()
  "The shape of a value that survives a JSON round trip.

A SATISFIES type rather than a structural one, because the shape is recursive and
DEFTYPE cannot say that.  It costs a full walk per TYPEP, so it belongs in
declarations and CHECK-TYPE rather than in a hot path."
  '(satisfies is-json-value))

;;; ---------------------------------------------------------------------------
;;; Structural comparison
;;; ---------------------------------------------------------------------------

(defun deep-equal-json (a b)
  "Return T when A and B hold the same JSON data.

Arrays compare element by element, objects by key set with entry order
disregarded.  Numbers compare with EQL, so an integer and a float of the same
value differ; the original's === calls them the same, having only one number type
to spend.

This is not COSMOKIT:DEEP-EQUAL.  That one unions the two key sets and reads a
missing entry as NIL, so an object stating a key and one omitting it compare
equal.  Right for configuration defaults, wrong for JSON, where the original
counts keys."
  (cond ((eql a b) t)
        ((or (vectorp a) (vectorp b))
         (and (vectorp a) (vectorp b)
              (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (deep-equal-json (aref a index) (aref b index)))))
        ((or (consp a) (consp b))
         (and (consp a) (consp b)
              (= (loop for (key) on a by #'cddr count key)
                 (loop for (key) on b by #'cddr count key))
              (loop for (key value) on a by #'cddr
                    for tail = (member key b :test #'equal)
                    always (and tail (deep-equal-json value (second tail))))))
        (t nil)))
