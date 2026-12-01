;;;; wire.lisp --- the parameter maps as the wire schema DEFINE-TOOL compiles
;;;;
;;;; The tool runtime's schema compiler takes a JSON Schema object whose members are
;;;; strings.  The parameter maps in SCHEMA.LISP are Lisp data — a plist keyed by
;;;; keywords — so this layer states the one translation between them:
;;;;
;;;;   a property name      :every-seconds → "every_seconds"
;;;;   a schema member      :additional-properties → "additionalProperties"
;;;;                        :one-of → "oneOf"
;;;;
;;;; Differences from the original:
;;;;   The original writes the maps as JavaScript object literals, so the names are
;;;;     already wire names.  Here the keyword spelling is the source of truth and the
;;;;     converter derives the wire name, which keeps one spelling in the Lisp data.

(in-package #:eikonal.harness.schedule.tool-schedule)

(alexandria:define-constant +schema-member-names+ '(("type" :type)
    ("description" :description)
    ("required" :required)
    ("properties" :properties)
    ("items" :items)
    ("additionalProperties" :additional-properties)
    ("oneOf" :one-of)
    ("enum" :enum))
  :test #'equalp
  :documentation "The wire spelling of each schema member, and the keyword the maps use.")

(defun wire-property-name (keyword)
  "KEYWORD as the wire spelling of a property name: lower case, `-' as `_'."
  (substitute #\_ #\- (string-downcase (symbol-name keyword))))

(defun %schema-member-name (keyword)
  (let ((found (assoc keyword (mapcar (lambda (pair) (cons (second pair) (first pair)))
                                      +schema-member-names+)
                      :test #'eq)))
    (if found (cdr found)
        (error "wire-schema: ~s is not a schema member" keyword))))

(defun wire-property-map (parameters)
  "PARAMETERS, a property map, as a wire properties object (no required array)."
  (loop for (name schema) on parameters by #'cddr
        append (list (wire-property-name name) (wire-schema schema))))

(defun wire-schema (value)
  "VALUE translated to the wire schema: string members, wire property names.

A plist is a schema object, its `:properties' a property map, its `:one-of' an array
of schemas; a list is an array of schemas; anything else is a value."
  (cond
    ;; A string is a vector, so it is answered before the vector branch.
    ((stringp value) value)
    ((and (listp value) (keywordp (first value)))
     (loop for (key item) on value by #'cddr
           append (list (%schema-member-name key)
                        (case key
                          (:properties (wire-property-map item))
                          (:one-of (map 'vector #'wire-schema item))
                          (t (wire-schema item))))))
    ((vectorp value) (map 'vector #'wire-schema value))
    ((listp value) (mapcar #'wire-schema value))
    (t value)))

(defun wire-properties (parameters)
  "PARAMETERS, a parameter map, as a wire properties object.

An empty map is the empty JSON object, not NIL: NIL is JSON false, and the schema
compiler refuses it as a property map."
  (let ((properties (wire-property-map parameters)))
    (if properties properties eikonal.harness.util.json:+empty-object+)))

(defun wire-parameters (parameters)
  "PARAMETERS as the complete wire object DEFINE-TOOL's `:parameters' takes.

A property flagged `:required' contributes its wire name to the object's `required'
array."
  (let ((required (loop for (name schema) on parameters by #'cddr
                        when (getf schema :required)
                          collect (wire-property-name name))))
    (append (wire-property-map parameters)
            (when required (list "required" (coerce required 'vector))))))
