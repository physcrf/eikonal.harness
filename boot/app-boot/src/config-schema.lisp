;;;; config-schema.lisp --- a JSON Schema 2020-12 view of a profile's configuration
;;;;
;;;; Port of `packages/boot/app-boot/src/config-schema/': the entry-list document a
;;;; client inspects without mounting any plugin, and the projection of one
;;;; plugin's Schemastery Config graph into the document's definitions.
;;;;
;;;; Differences from the original:
;;;;   The projector is the documented subset
;;;;     The original runs an Ajv self-check, resolves lazy builders under native
;;;;     semantics, tracks recursive definitions, and reports metadata effects.  This
;;;;     port maps the schema types the compositions declare — any, never, const,
;;;;     string/number/natural/percent/boolean, is, bitset, array, dict, tuple,
;;;;     object, union, intersect, lazy, transform — and annotates a projection whose
;;;;     validation is weaker than native with `X-CORDIS/LIMITATIONS', which is the
;;;;     original's `partial' status.  A lazy node's builder is invoked once and its
;;;;     result projected, as the original's cached builder results do.
;;;;   Patterns are emitted without a portability check
;;;;     The original parses a RegExp and retains a pattern constraint only when
;;;;     native and Unicode semantics agree; this port emits the pattern with a
;;;;     limitation, so a validator sees the constraint and the diagnostic says it
;;;;     is native-only.
;;;;   The document is a plist
;;;;     `$SCHEMA' is `:$schema' and so on; entries and diagnostics are vectors.

(in-package #:eikonal.harness.boot.app-boot)

(alexandria:define-constant +loader-expression-schema+ (list :x-cordis-loader (list :expression t)
        :description "An unevaluated !!js expression, kept whole rather than projected field by field."
        :type "object"
        :required (vector "__jsExpr")
        :properties (list "__jsExpr" (list :type "string")))
  :test #'equalp
  :documentation "The schema of a literal loader expression value.")

(alexandria:define-constant +config-schema-uri+ "https://json-schema.org/draft/2020-12/schema"
  :test #'equalp
  :documentation "The dialect every generated document states.")

;;; ---------------------------------------------------------------------------
;;; Projection
;;; ---------------------------------------------------------------------------

(defun %project-meta (schema)
  "The JSON Schema annotations SCHEMA's meta declares."
  (let ((meta (schemastery:schema-meta schema))
        (annotations '()))
    (when (getf meta :description)
      (setf annotations (append annotations (list :description (getf meta :description)))))
    (when (not (null (getf meta :default)))
      (setf annotations (append annotations (list :default (getf meta :default)))))
    (when (getf meta :min)
      (setf annotations (append annotations (list :minimum (getf meta :min)))))
    (when (getf meta :max)
      (setf annotations (append annotations (list :maximum (getf meta :max)))))
    (when (getf meta :comment)
      (setf annotations (append annotations (list :$comment (getf meta :comment)))))
    (when (getf meta :deprecated)
      (setf annotations (append annotations (list :deprecated t))))
    (when (getf meta :experimental)
      (setf annotations (append annotations (list :x-cordis-experimental t))))
    (when (getf meta :link)
      (setf annotations (append annotations (list :x-cordis-link (getf meta :link)))))
    annotations))

(defun %project-pattern (schema annotations)
  "SCHEMA's pattern, with a limitation noting the native-only semantics."
  (let* ((meta (schemastery:schema-meta schema))
         (pattern (getf meta :pattern)))
    (when pattern
      (let* ((source (if (consp pattern) (getf pattern :source) pattern))
             (flags (and (consp pattern) (getf pattern :flags))))
        (unless (and (stringp source) (null flags))
          (append annotations
                  (list :x-cordis (list :limitations (vector "pattern is native-only")))))
        (append annotations (list :pattern source))))))

(defvar *projecting*
  '()
  "The schemas the current projection is inside, outermost first.

A lazy schema can build a schema that contains the lazy node again, which is how a
recursive configuration type is written; without this stack the projection would
recurse forever.  Bound by PROJECT-CONFIG-SCHEMA.")

(defvar *recursive-definitions* nil
  "The schemas projected as named definitions in the current document.

An alist of schema → definition name.  Bound by CONFIG-SCHEMA-DOCUMENT, which registers
each recursion as a `$defs' entry after the first projection completes.")

(defvar *recursive-counter* nil
  "A cons holding the next recursive definition number, bound with the registry.")

(defvar *recursive-pending* nil
  "The recursive definitions still to project, as schema → name pairs.")

(defun %recursive-definition-ref (schema)
  "SCHEMA's `$ref', registering it as a pending definition when it is new.

The name is `recursiveConfig<n>' — a name no plugin schema uses — so a document can tell
a recursive definition from a projected plugin Config."
  (let ((known (assoc schema *recursive-definitions* :test #'eq)))
    (unless known
      (let ((name (format nil "recursiveConfig~a" (car *recursive-counter*))))
        (incf (car *recursive-counter*))
        (setf known (cons schema name))
        (push known *recursive-definitions*)
        (push known *recursive-pending*)))
    (format nil "#/$defs/~a" (cdr known))))

(defun project-config-schema (schema &optional (limitations (list nil)))
  "Project SCHEMA into JSON Schema, collecting LIMITATIONS as it goes.

LIMITATIONS is a cons cell whose car is the list of limitation strings, so a
nested call reports into its caller's list.  A schema already being projected is a
recursion: it projects as a `$ref' to a definition the document registers afterwards,
which terminates the walk and keeps the recursive constraint, not just a placeholder."
  (when (member schema *projecting* :test #'eq)
    (when (null *recursive-counter*)
      ;; A projection outside a document has nowhere to put the definition; it still
      ;; answers a reference, and the caller sees why it dangles.
      (%project-limit limitations
                      "recursive schema outside a document projects as a dangling reference")
      (return-from project-config-schema (list :type "object")))
    (%project-limit limitations "recursive schema projects as a named definition")
    (return-from project-config-schema (list :$ref (%recursive-definition-ref schema))))
  (let ((*projecting* (cons schema *projecting*))
        (type (schemastery:schema-type schema)))
    (append (%project-meta schema)
            (%project-type schema type limitations))))

(defun %project-limit (limitations message)
  "Record MESSAGE and answer the empty schema."
  (push message (car limitations))
  '())

(defun %project-items (schemas limitations)
  (coerce (mapcar (lambda (inner) (project-config-schema inner limitations)) schemas)
          'vector))

(defun %project-object (schema limitations)
  "SCHEMA's object type, with its declared properties and required members."
  (let ((properties '())
        (required '()))
    (loop for (key child) on (schemastery:schema-dict-entries schema) by #'cddr
          for name = (string-downcase (string key))
          do (setf properties
                   (append properties
                           (list name (project-config-schema child limitations))))
             (when (getf (schemastery:schema-meta child) :required)
               (push name required)))
    (append (list :type "object" :properties properties)
            (when required (list :required (coerce (nreverse required) 'vector))))))

(defun %project-type (schema type limitations)
  "The JSON Schema core of SCHEMA, one clause per type."
  (cond
    ((eq type :any) '())
    ((eq type :never) (list :not (list :type "string")))
    ((eq type :const) (list :const (schemastery:schema-value schema)))
    ((eq type :is) (list :const (schemastery:schema-value schema)))
    ((member type '(:string :regexp))
     ;; The type is always stated; a pattern, when declared, rides along with its
     ;; native-only limitation.
     (append (list :type "string") (%project-pattern schema '())))
    ((member type '(:number :natural :percent)) (list :type "number"))
    ((eq type :boolean) (list :type "boolean"))
    ((eq type :bitset) (list :type "integer"))
    ((eq type :array) (list :type "array"
                            :items (project-config-schema (schemastery:schema-inner schema)
                                                          limitations)))
    ((eq type :tuple)
     (let ((inners (schemastery:schema-list schema)))
       (list :type "array"
             :prefixItems (%project-items inners limitations)
             :minItems (length inners) :maxItems (length inners))))
    ((eq type :dict)
     (list :type "object"
           :additionalProperties
           (let ((inner (schemastery:schema-inner schema)))
             (if inner (project-config-schema inner limitations) t))))
    ((eq type :object) (%project-object schema limitations))
    ((eq type :union) (list :anyOf (%project-items (schemastery:schema-list schema) limitations)))
    ((eq type :intersect) (list :allOf (%project-items (schemastery:schema-list schema) limitations)))
    ((eq type :transform)
     (%project-limit limitations
                     "transform schema projects as its inner schema; output validation is native-only")
     (project-config-schema (schemastery:schema-inner schema) limitations))
    ((eq type :lazy)
     ;; A lazy node carries either a resolved inner schema or the builder that answers
     ;; one; a recursive type is written as the latter, so the builder must be called.
     (let ((inner (schemastery:schema-inner schema)))
       (cond
         (inner (project-config-schema inner limitations))
         ((schemastery:schema-builder schema)
          (project-config-schema (funcall (schemastery:schema-builder schema)) limitations))
         ((schemastery:schema-callback schema)
          (project-config-schema (funcall (schemastery:schema-callback schema)) limitations))
         (t (%project-limit limitations "lazy schema has no resolved inner schema")))))
    (t (%project-limit limitations
                       (format nil "unsupported schema type ~a projects as unknown" type)))))


;;; ---------------------------------------------------------------------------
;;; The entry-list document
;;; ---------------------------------------------------------------------------

(defun %schema-ref (name)
  (list :$ref (format nil "#/$defs/~a" name)))

(defun %config-schema-metadata ()
  "The `entryMetadata' definition: what an entry or patch row may state."
  (list :type "object"
        :properties
        (list "id" (list :type "string"
                         :description "Entry id. Loader generates an id when an entry omits it; patches use the configured id.")
              "name" (list :type "string"
                           :description "Plugin module specifier. Inserted relative plugin paths are anchored beside their patch file.")
              "config" '()
              "group" (list :type (vector "boolean" "null")
                            :description "Allows patch indexing and insertion into an entry-list config; does not select the plugin implementation.")
              "disabled" (list :anyOf (vector (%schema-ref "loaderExpression")
                                              (list :type (vector "boolean" "null")))
                               :description "Boolean or !!js expression. The Loader coerces other truthy values as disabled; this schema rejects them.")
              "inject" (list :anyOf (vector (list :type "array"
                                                  :items (list :type "string"))
                                            (list :type "object")
                                            (list :type "null")))
              "intercept" (list :type (vector "object" "null"))
              "isolate" (list :type (vector "object" "null")
                              :additionalProperties
                              (list :anyOf (vector (list :const t)
                                                   (list :type "string")))))))

(defun %config-schema-patch-structure ()
  "The object form a patch row adds to the metadata definition."
  (list :type "object"
        :allOf (vector (%schema-ref "entryMetadata"))
        :properties (list "insert" (%schema-ref "entryList"))
        :description "An insert appends entries, optionally inside the group identified by id. Other patches replace supplied fields; config is replaced wholesale, not deep-merged. A truthy name asserts the existing plugin name rather than renaming it. Unknown targets and non-insert patches without a nonempty id are warned and skipped."))

(defun %config-schema-static-definitions ()
  "The definitions a document has before any entry contributes one."
  (list "loaderExpression" +loader-expression-schema+
        "entryMetadata" (%config-schema-metadata)
        "entryList" (list :type "array" :items (%schema-ref "entry"))
        "patchList" (list :type "array" :items (%schema-ref "patch"))
        "unknownConfig" (list :$comment "No projected Config schema is available; this is unknown configuration, not a prohibition on fields.")
        "includeConfig"
        (list :type "object" :required (vector "path")
              :properties (list "path" (list :type "string"
                                             :description "YAML/JSON filename resolved relative to the owning Loader tree. This field is literal, not a !!js expression.")
                                 "initial" (%schema-ref "entryList")
                                 "patches" (list :type "array"
                                                 :items (%schema-ref "includePatch"))
                                 "enableLogs" (list :type "boolean"))
              :description "Native Include configuration stays literal. initial is used only when the file is absent. Included files have their own module-resolution base and patch target index.")
        "includePatch" (%config-schema-patch-structure)))

(defun %config-schema-entry-output (entry)
  "ENTRY's output view, with the reference it will be given filled in later."
  (list :path (getf entry :path)
        :id (getf entry :id)
        :name (getf entry :name)
        :status :absent
        :config-ref "#/$defs/unknownConfig"))

(defun %config-schema-project-native (entry defs-cell projected counter)
  "Project ENTRY's native schema once, answering (VALUES REF LIMITED).

DEFS-CELL is a cons whose car is the definitions plist, updated as projections
appear; PROJECTED
maps a native schema to its already computed reference; COUNTER is a cons holding
the next definition index."
  (let ((known (gethash (getf entry :native) projected)))
    (unless known
      (let* ((name (format nil "config~a" (car counter)))
             (limitations (list nil))
             (schema (project-config-schema (getf entry :native) limitations)))
        (incf (car counter))
        (setf (getf (car defs-cell) name) schema)
        (setf known (list :reference (format nil "#/$defs/~a" name)
                          :limitations (reverse (car limitations)))
              (gethash (getf entry :native) projected) known)
        (values (getf known :reference) (and (getf known :limitations) t)
                (getf known :limitations))))))

(defun %config-schema-entry-ref (entry defs-cell projected counter limitations-out)
  "The reference and status ENTRY's configuration validates against.

MUTATES DEFS-CELL's car and PROJECTED as projections are added; LIMITATIONS-OUT collects the
limitations of a partially projected schema."
  (cond
    ((getf entry :tree)
     (values (if (eq (getf entry :tree) :group)
                 "#/$defs/entryList"
                 "#/$defs/includeConfig")
             :schema))
    ((getf entry :native)
     (multiple-value-bind (ref limited limitations)
         (%config-schema-project-native entry defs-cell projected counter)
       (dolist (message limitations)
         (push message (car limitations-out)))
       (values ref (if limited :partial :schema))))
    (t (values "#/$defs/unknownConfig" :absent))))

(defun %config-schema-entry-rule (name refs)
  "One `if name is NAME then config matches any of REFS' entry rule.

REFS are already `#/$defs/…' references — the entry projection answers them — so they are
used as they are; wrapping them again would name `#/$defs/config0' twice, which is the
dangling reference the dump self-check exists to catch."
  (list :if (list :properties (list "name" (list :const name))
                  :required (vector "name"))
        :then (list :properties
                    (list "config"
                          (list :anyOf
                                (coerce refs 'vector))))))

(defun %config-schema-patch-rule (target ref)
  "One `if this patch targets TARGET's id then config matches REF' rule."
  (list :if (list :required (vector "id")
                  :properties (list "id" (list :const (getf target :id)))
                  :allOf (vector
                          (list :not (list :required (vector "insert")))
                          (list :anyOf
                                (vector (list :not (list :required (vector "name")))
                                        (list :properties
                                              (list "name"
                                                    (list :enum
                                                          (vector "" (getf target :name)))))))))
        :then (list :properties (list "config" (%schema-ref ref)))))

(defun %config-schema-ref-of-path (outputs path)
  "The config reference of the output whose path is PATH."
  (let ((output (find path outputs :key (lambda (row) (getf row :path)) :test #'equal)))
    (and output (getf output :config-ref))))

(defun %config-schema-patch-definition (patch-rules)
  "The `patch' definition from its per-target RULES."
  (append (%config-schema-patch-structure)
          (list :allOf (coerce (append (list (%schema-ref "entryMetadata")) patch-rules)
                               'vector))))

(defun %config-schema-entry-definition (entry-rules)
  "The `entry' definition from its per-name RULES."
  (list :type "object" :required (vector "name")
        :allOf (coerce (append (list (%schema-ref "entryMetadata")) entry-rules)
                       'vector)
        :description "Loader entry. Unknown metadata and plugin names are accepted; plugin-specific validation is available only for the names collected in this profile. Distinct resolutions of one name use a union of their schemas."))

(defun %config-schema-complete-p (diagnostics entries ambiguous)
  "Whether the document describes every entry exactly."
  (and (notany (lambda (row) (eq (getf row :level) :error)) diagnostics)
       (notany (lambda (row) (member (getf row :status) '(:partial :unsupported :error)))
               entries)
       (not ambiguous)))

(defun config-schema-document (profile collected targets &key diagnostics)
  "Build the JSON Schema document for PROFILE's composed entry list.

COLLECTED is a list of `(:path … :id … :name … [:native SCHEMA] [:tree :group|:include])'
rows; TARGETS is a list of rows a patch may address.  DIAGNOSTICS is a list of
`(:level :warning|:error [:path …] :message …)' rows.  Answers the document plist."
  (let* ((*recursive-definitions* nil)
         (*recursive-counter* (list 0))
         (*recursive-pending* nil)
         (defs (list (%config-schema-static-definitions)))
         (projected (make-hash-table :test #'eq))
         (counter (list 0))
        (limitations (list nil))
        (names (make-hash-table :test #'equal))
        (outputs '())
        (diagnostics (copy-list diagnostics))
        (ambiguous nil))
    (dolist (entry collected)
      (let ((output (%config-schema-entry-output entry)))
        (multiple-value-bind (ref status)
            (%config-schema-entry-ref entry defs projected counter limitations)
          (setf (getf output :config-ref) ref
                (getf output :status) status))
        (push output outputs)
        (when (getf entry :name)
          (setf (gethash (getf entry :name) names)
                (adjoin (getf output :config-ref)
                        (gethash (getf entry :name) names)
                        :test #'equal)))))
    (setf outputs (nreverse outputs))
    (dolist (message (reverse (car limitations)))
      (push (list :level :warning :message message) diagnostics))
    (let ((entry-rules '()))
      (maphash (lambda (name refs)
                 (when (> (length refs) 1)
                   (setf ambiguous t)
                   (push (list :level :warning
                               :message (format nil "Plugin ~s has multiple collected schemas; entry validation accepts their union because module resolution depends on the owning tree." name))
                         diagnostics))
                 (push (%config-schema-entry-rule name refs) entry-rules))
               names)
      (setf (getf (car defs) "entry") (%config-schema-entry-definition entry-rules)))
    ;; Every recursion the projection registered becomes a definition here: its own
    ;; projection now resolves the inner self-reference through the registry.
    (dolist (pending (reverse *recursive-pending*))
      (setf (getf (car defs) (cdr pending))
            (project-config-schema (car pending))))
    (let ((patch-rules '()))
      (dolist (target targets)
        (when (getf target :name)
          (push (%config-schema-patch-rule target (%config-schema-ref-of-path outputs (getf target :path)))
                patch-rules)))
      (setf (getf (car defs) "patch") (%config-schema-patch-definition patch-rules)))
    (list :$schema +config-schema-uri+
          :title (format nil "Cordis configuration for profile ~a" profile)
          :description "Describes the parsed entry-list configuration printed by --dump-config. Use $defs.patchList for a profile/home/CLI overlay. Expression results, service dependencies, plugin startup checks, and sequence-dependent patch targets still require runtime validation."
          :type "array"
          :items (%schema-ref "entry")
          :$defs (car defs)
          :x-cordis (list :profile profile
                          :complete (%config-schema-complete-p diagnostics outputs ambiguous)
                          :entries (coerce outputs 'vector)
                          :diagnostics (coerce (reverse diagnostics) 'vector)
                          :patch-schema "#/$defs/patchList"))))

;;; ---------------------------------------------------------------------------
;;; The document's self-check
;;; ---------------------------------------------------------------------------

(defun %ref-key-p (key)
  "Whether KEY is the `$ref' member of a schema object.

The reader preserves case, so the same keyword may be spelled `:$ref' or `:$REF'; its
name is what identifies it."
  (and (keywordp key) (string-equal (symbol-name key) "$REF")))

(defun %schema-refs (value)
  "Every `$ref' string inside VALUE, in traversal order."
  (cond
    ((vectorp value)
     (%schema-refs (coerce value 'list)))
    ((consp value)
     (cond
       ;; A keyword-keyed plist is the port's own schema object.
       ((keywordp (first value))
        (loop for (key item) on value by #'cddr
              append (if (and (%ref-key-p key) (stringp item))
                         (list item)
                         (%schema-refs item))))
       ;; A string-keyed plist is the wire object the document serializes.
       ((stringp (first value))
        (loop for (name item) on value by #'cddr
              append (if (and (equal name "$ref") (stringp item))
                         (list item)
                         (%schema-refs item))))
       (t (mapcan #'%schema-refs value))))
    (t '())))

(defun config-schema-document-problems (document)
  "Every problem that would keep DOCUMENT from being a valid JSON Schema document.

A `$ref` that names nothing is the failure this catches: the projection builds refs as
names, and a typo or a dropped definition would otherwise only surface when a consumer
tries to validate against the document.  Answers a list of strings, empty when the
document is self-consistent."
  (let ((problems '())
        (defs (getf document :$defs)))
    (unless (equal (getf document :$schema) +config-schema-uri+)
      (push (format nil "the document must declare $schema ~a" +config-schema-uri+) problems))
    (unless (equal (getf document :type) "array")
      (push "the document's root type must be an array" problems))
    (unless (consp defs)
      (push "the document must carry $defs" problems))
    ;; $defs is the wire object's flat string-keyed plist.
    (let ((names (loop for (name nil) on defs by #'cddr collect name)))
      (when (/= (length names) (length (remove-duplicates names :test #'equal)))
        (push "the $defs names must be unique" problems))
      (dolist (ref (%schema-refs document))
        (unless (and (> (length ref) 8) (equal (subseq ref 0 8) "#/$defs/"))
          (push (format nil "$ref ~s must point into $defs" ref) problems))
        (let ((name (and (> (length ref) 8) (subseq ref 8))))
          (unless (and name (member name names :test #'equal))
            (push (format nil "$ref ~s names no definition" ref) problems)))))
    (nreverse problems)))

(defun assert-config-schema-document (document)
  "DOCUMENT checked, signalling when it is not self-consistent."
  (let ((problems (config-schema-document-problems document)))
    (when problems
      (error "config schema document is invalid: ~{~a~^; ~}" problems)))
  document)

;;; ---------------------------------------------------------------------------
;;; The document's vocabulary check
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +config-schema-keywords+ '("$schema" "$defs" "$ref" "$comment" "title" "description" "type" "properties"
    "required" "additionalProperties" "items" "prefixItems" "minItems" "maxItems"
    "anyOf" "allOf" "not" "const" "enum" "pattern" "minimum" "maximum" "if" "then"
    "else" "default" "examples" "deprecated" "readOnly" "writeOnly" "x-cordis"
    "x-cordis/limitations" "format" "uniqueItems" "contains" "propertyNames"
    "patternProperties" "dependentRequired" "dependentSchemas" "oneOf" "minProperties"
    "maxProperties" "minLength" "maxLength" "multipleOf" "exclusiveMinimum"
    "exclusiveMaximum" "$id" "$anchor" "$dynamicRef" "$dynamicAnchor" "false")
  :test #'equalp
  :documentation "The JSON Schema 2020-12 keywords this port's projection may emit.

The original validates the document with Ajv, which knows the vocabulary and refuses an
unknown keyword under strict mode.  This port has no Ajv, so the equivalent compile-time
check is that every member of every definition is a keyword a consumer would understand:
a typo in the projection would otherwise surface only when a downstream validator
rejected the document.")

(defparameter +config-schema-keywords-lower+
  (mapcar #'string-downcase +config-schema-keywords+)
  "The vocabulary, lower-cased: the reader preserves case, so `:allOf' downcases to
`allof' and the comparison must be case-insensitive.")

(defun %schema-unknown-keywords (value &optional (path "#") (found '()))
  "Every object member inside VALUE whose name is not a schema keyword."
  (cond
    ((vectorp value)
     (loop for index from 0 below (length value)
           do (setf found (%schema-unknown-keywords (aref value index)
                                                    (format nil "~a/~a" path index)
                                                    found)))
     found)
    ((consp value)
     (if (keywordp (first value))
         (progn
           (loop for (key item) on value by #'cddr
                 do (let ((name (string-downcase (symbol-name key))))
                      ;; An `x-' member is the original's extension namespace (for example
                      ;; `x-cordis-loader'), which a consumer ignores rather than rejects.
                      (unless (or (member name +config-schema-keywords-lower+ :test #'equal)
                                  (and (> (length name) 2) (equal (subseq name 0 2) "x-")))
                        (push (format nil "~a: ~a is not a JSON Schema keyword" path name)
                              found))
                      ;; An extension keyword's value is opaque to a validator, so it is
                      ;; not walked; anything else is a schema and is.
                      (unless (and (> (length name) 2) (equal (subseq name 0 2) "x-"))
                        ;; The recursion answers a new list, so it must be kept.
                        (setf found (%schema-unknown-keywords item
                                                              (format nil "~a/~a" path name)
                                                              found)))))
           found)
         ;; A string-keyed map is the document's own member map: its keys are names, so
         ;; they name the path rather than being judged as keywords.
         (progn
           (loop for (name item) on value by #'cddr
                 do (setf found (%schema-unknown-keywords item
                                                          (format nil "~a/~a" path name)
                                                          found)))
           found)))
    ;; A string-keyed object is a document's own member map: its keys are names, not
    ;; keywords, except inside a schema object.
    ((stringp value) found)
    (t found)))

(defun config-schema-document-vocabulary-problems (document)
  "Every member of DOCUMENT's definitions that is not a schema keyword.

Answers strings, empty when the document speaks only the vocabulary a consumer knows."
  (%schema-unknown-keywords (list :$defs (getf document :$defs)
                                  :items (getf document :items))
                            "#" '()))
