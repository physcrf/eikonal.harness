;;;; redact.lisp --- structural secret redaction
;;;;
;;;; Port of `packages/settings/settings/src/redact.ts`.
;;;;
;;;; `role('secret')` fields are removed from a value before it crosses a wire
;;;; boundary, and a sidecar records each schema-declared secret position and
;;;; whether it currently holds a value, so a configuration surface can render a
;;;; write-only input without ever receiving the secret itself.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A node is a schema, not a structural view
;;;;     `SchemaNode` names the three relations the walker uses — `type`, `meta`,
;;;;     `dict`, `inner` — and treats anything else on the instance as absent.
;;;;     Here the node is a SCHEMA and those relations are its own accessors, so a
;;;;     caller cannot hand the walker a shape that is not a schema.  What the
;;;;     original's tolerance of a missing relation map was for still holds: an
;;;;     object schema with no declared entries and a dictionary with no element
;;;;     schema both walk their value through unchanged.
;;;;
;;;;   Omission is a second value
;;;;     The original returns `undefined` for a removed field and tests for it.
;;;;     A plist cannot say "no value" — NIL is JSON false here, a value of its
;;;;     own — so the walk answers two values: the stripped value and whether the
;;;;     field survives.  Only the object and dictionary containers act on the
;;;;     second.  An array keeps its length, an element that is itself a secret
;;;;     becoming JSON null (the symbol `NULL'), which is what the original's
;;;;     `map` over `undefined` entries leaves behind once the array is written.
;;;;
;;;;   `set` means the field is there
;;;;     The original asks whether the value is `undefined`, which is the only
;;;;     way a JavaScript object can say "not there".  A plist states presence by
;;;;     holding the key, and a field holding false or null is present, so
;;;;     presence is carried through the walk rather than inferred from the
;;;;     value.
;;;;
;;;; One thing is not ported.  The original's TODO to fail closed on a secret
;;;; reachable only through a union, an intersection, or a transform is a note
;;;; about a behaviour it does not have either: such a secret is returned
;;;; verbatim, with nothing recording that it was missed.  Reproducing the gap is
;;;; the faithful choice while the fail-closed behaviour does not exist upstream.

(in-package #:eikonal.harness.settings.settings)

(defun secret-node-p (node)
  "Whether NODE declares itself a secret."
  (eq (object-field (schemastery:schema-meta node) :role) :secret))

(defun walk-secrets (node value present path found)
  "Return two values: VALUE with the secrets NODE declares removed, and whether it survives.

PRESENT says whether the field being walked is stated at all, which is what a
recorded secret's own `set` reports.  PATH is the path from the section root,
grown by one segment per container the walk enters.  FOUND is a one-element box
holding the positions found, newest first — a box rather than a list because a
PUSH into a parameter would only rebind this frame's copy of it."
  (cond
    ((null node) (values value present))
    ((secret-node-p node)
     (push (list :path (coerce path 'vector) :set present) (car found))
     (values nil nil))
    (t
     (case (schemastery:schema-type node)
       (:object (walk-secret-object node value present path found))
       (:dict (walk-secret-dict node value present path found))
       (:array (walk-secret-array node value present path found))
       ;; A secret reachable only through a union, an intersection, or a
       ;; transform is returned verbatim; see the file header.
       (t (values value present))))))

(defun walk-secret-object (node value present path found)
  "Walk one object-shaped value against NODE's declared properties.

Entries the schema does not declare are kept verbatim, and a declared property
whose stripped value does not survive is left out — which is what makes a removed
secret absent rather than null."
  (let* ((properties (schemastery:schema-dict-entries node))
         (source (and (object-p value) value))
         (rebuilt '()))
    ;; PREPENDED and reversed at the end, so the spine is consed once per kept
    ;; entry rather than copied once per kept entry.
    (when source
      (loop for (key item) on (object-entries source) by #'cddr
            unless (nth-value 1 (object-field properties key))
              do (setf rebuilt (revappend (list key item) rebuilt))))
    (loop for (key child) on properties by #'cddr
          do (multiple-value-bind (entry stated)
                 (if source (object-field source key) (values nil nil))
               (multiple-value-bind (stripped keep)
                   (walk-secrets child entry stated (append path (list key)) found)
                 (when keep
                   (setf rebuilt (revappend (list key stripped) rebuilt))))))
    (setf rebuilt (nreverse rebuilt))
    ;; A value that is not an object, with nothing to rebuild, is returned as it
    ;; stands rather than being replaced by a container the walk invented.
    (if (and (null source) (null rebuilt))
        (values value present)
        (values (if rebuilt rebuilt +empty-object+) t))))

(defun walk-secret-dict (node value present path found)
  "Walk one dictionary-shaped value, dropping an entry whose whole value is a secret."
  (if (object-p value)
      (let ((rebuilt '()))
        ;; PREPENDED and reversed at the end, so the spine is consed once per kept
        ;; entry rather than copied once per kept entry.
        (loop for (key item) on (object-entries value) by #'cddr
              do (multiple-value-bind (stripped keep)
                     (walk-secrets (schemastery:schema-inner node) item t
                                   (append path (list key)) found)
                   (when keep
                     (setf rebuilt (revappend (list key stripped) rebuilt)))))
        (values (if rebuilt (nreverse rebuilt) +empty-object+) t))
      (values value present)))

(defun walk-secret-array (node value present path found)
  "Walk one array-shaped value, keeping its length.

An element that is itself a secret becomes JSON null, the symbol `NULL', because
the original's `map` leaves the `undefined` its walk returned in place and an
`undefined' array entry is what `JSON.stringify` writes as null."
  (if (and (vectorp value) (eq (array-element-type value) t))
      (values (coerce (loop for index from 0 below (length value)
                            collect (multiple-value-bind (stripped keep)
                                        (walk-secrets
                                         (schemastery:schema-inner node)
                                         (aref value index) t
                                         (append path
                                                 (list (princ-to-string index)))
                                         found)
                                      (if keep stripped 'null)))
                      'vector)
              t)
      (values value present)))

(defun redact-secrets (schema value)
  "Remove every `role('secret')` field SCHEMA declares from VALUE.

The walk follows object, dictionary, and array containers; a secret must be
declared directly on a field reachable through those containers.  The input is
never mutated.  The result is a plist holding the stripped detached value and the
ordered secret positions, each a plist of `:path` and `:set`."
  (let ((found (list nil)))
    (list :value (walk-secrets schema value t '() found)
          :secrets (coerce (nreverse (car found)) 'vector))))
