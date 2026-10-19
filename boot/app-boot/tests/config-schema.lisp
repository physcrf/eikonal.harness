;;;; config-schema.lisp --- the JSON Schema projection

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun json-field (object key)
  "OBJECT's member named KEY, matching the keyword and string spellings alike."
  (loop for (name value) on object by #'cddr
        when (and name (string-equal (string name) key)) return value))

(test a-schema-projects-its-type-and-annotations
  (let ((schema (schemastery:schema-description
                 (schemastery:schema-default (schemastery:schema-string) "fast") "Speed")))
    (let ((projected (project-config-schema schema)))
      (is (equal "string" (json-field projected "type")))
      (is (equal "Speed" (json-field projected "description")))
      (is (equal "fast" (json-field projected "default")))))
  ;; Ranges become minimum/maximum.
  (let ((projected (project-config-schema
                    (schemastery:schema-max (schemastery:schema-min (schemastery:schema-number) 1) 10))))
    (is (equal "number" (json-field projected "type")))
    (is (= 1 (json-field projected "minimum")))
    (is (= 10 (json-field projected "maximum")))))

(test an-object-projects-its-properties-and-required-members
  (let* ((schema (schemastery:schema-object
                  (list :mode (schemastery:schema-required (schemastery:schema-string) t)
                        :retries (schemastery:schema-default (schemastery:schema-natural) 2))))
         (projected (project-config-schema schema))
         (properties (json-field projected "properties")))
    (is (equal "object" (json-field projected "type")))
    (is (equal '("mode") (coerce (json-field projected "required") 'list)))
    (is (equal "string" (json-field (json-field properties "mode") "type")))
    (is (equal "number" (json-field (json-field properties "retries") "type")))))

(test a-constant-projects-as-its-value
  (let ((projected (project-config-schema (schemastery:schema-const "fixed"))))
    (is (equal "fixed" (json-field projected "const")))))

(test a-weaker-projection-says-so-with-a-limitation
  ;; A transform validates its output natively, so the projection notes the gap.
  (let* ((limitations (list nil))
         (inner (schemastery:schema-string))
         (projected (project-config-schema
                     (schemastery:schema-transform inner (lambda (value) value))
                     limitations)))
    (declare (ignore projected))
    (is (= 1 (length (car limitations))))
    (is (search "transform" (first (car limitations)))))
  ;; An unsupported type projects as unknown, with the limitation.
  (let* ((limitations (list nil))
         (projected (project-config-schema (schemastery:schema-function) limitations)))
    (is (null projected))
    (is (= 1 (length (car limitations))))))

(defun schema-doc (&optional (collected nil) (targets nil) (diagnostics nil))
  (config-schema-document "default" collected targets :diagnostics diagnostics))

(test the-document-carries-its-dialect-entries-and-annotation
  (let* ((native (schemastery:schema-object
                  (list :mode (schemastery:schema-default (schemastery:schema-string) "fast"))))
         (doc (schema-doc (list (list :path "/e/0" :id "llm" :name "llm-deepseek" :native native)
                                (list :path "/e/1" :id "grp" :name "cordis:group" :tree :group))
                          (list (list :path "/e/0" :id "llm" :name "llm-deepseek")))))
    (is (equal +config-schema-uri+ (json-field doc "$schema")))
    (is (search "profile default" (json-field doc "title")))
    (is (equal "array" (json-field doc "type")))
    (let* ((defs (json-field doc "$defs"))
           (annotation (json-field doc "x-cordis"))
           (entries (json-field annotation "entries")))
      ;; One projection per distinct native schema, plus the static definitions.
      (is (not (null (json-field defs "config0"))))
      (is (not (null (json-field defs "entryList"))))
      (is (not (null (json-field defs "patchList"))))
      (is (not (null (json-field defs "entry"))))
      (is (not (null (json-field defs "patch"))))
      ;; The entries point at their references.
      (is (equal "#/$defs/config0" (json-field (aref entries 0) "config-ref")))
      (is (equal "#/$defs/entryList" (json-field (aref entries 1) "config-ref")))
      ;; The annotation names the profile, completeness, and the patch schema.
      (is (equal "default" (json-field annotation "profile")))
      (is (eq t (json-field annotation "complete")))
      (is (equal "#/$defs/patchList" (json-field annotation "patch-schema")))))

(test an-unknown-plugin-and-a-weak-projection-lower-completeness
  ;; An entry with no schema and no native carrier is unknown configuration, which
  ;; does not by itself make the document incomplete.
  (let ((doc (schema-doc (list (list :path "/e/0" :id "x" :name "unknown-plugin")))))
    (is (eq t (json-field (json-field doc "x-cordis") "complete")))
    (is (equal "#/$defs/unknownConfig"
               (json-field (aref (json-field (json-field doc "x-cordis") "entries") 0)
                           "config-ref"))))
  ;; A projection that had to give up exactness is partial, and the document says so.
  (let* ((native (schemastery:schema-transform (schemastery:schema-string)
                                               (lambda (value) value)))
         (doc (schema-doc (list (list :path "/e/0" :id "x" :name "p" :native native)))))
    (is (eq nil (json-field (json-field doc "x-cordis") "complete")))
    (is (equal :partial
               (json-field (aref (json-field (json-field doc "x-cordis") "entries") 0)
                           "status"))))
  ;; An error diagnostic makes it incomplete too.
  (let ((doc (schema-doc '() '() (list (list :level :error :message "boom")))))
    (is (eq nil (json-field (json-field doc "x-cordis") "complete")))))
)


;;; ---------------------------------------------------------------------------
;;; The document's self-check
;;;

(defun self-check-schema ()
  "A minimal but valid schema document of the shape the projection answers."
  (list :$schema eikonal.harness.boot.app-boot::+config-schema-uri+
        :type "array"
        :items (list :$ref "#/$defs/entry")
        :$defs (list "entry" (list :type "object"))))

(test a-valid-document-has-no-problems
  (is (null (config-schema-document-problems (self-check-schema))))
  ;; The assertion answers the document it checked.
  (is (equal (self-check-schema) (assert-config-schema-document (self-check-schema)))))

(test a-dangling-ref-and-a-wrong-root-are-reported
  ;; The referenced definition is missing.
  (let ((document (list :$schema eikonal.harness.boot.app-boot::+config-schema-uri+
                        :type "array"
                        :items (list :$ref "#/$defs/entry")
                        :$defs (list "other" (list :type "object")))))
    (let ((problems (config-schema-document-problems document)))
      (is (not (null problems)))
      (is (some (lambda (problem) (search "names no definition" problem)) problems))))
  ;; The root type and the schema URI are both checked.
  (let ((document (list :type "object" :$defs (list "entry" (list :type "object")))))
    (let ((problems (config-schema-document-problems document)))
      (is (some (lambda (problem) (search "root type" problem)) problems))
      (is (some (lambda (problem) (search "must declare $schema" problem)) problems)))))

;;; ---------------------------------------------------------------------------
;;; Recursive schemas
;;;

(test a-recursive-schema-projects-as-an-open-object-with-a-limitation
  ;; A tree node whose children are the same node: the canonical recursive config type.
  ;; LET + SETF, not LET*: the builder must close over the binding that is assigned,
  ;; not over an earlier one that stays NIL.
  (let ((node nil)
        (limitations (list nil)))
    (setf node (schemastery:schema-object
                (list :name (schemastery:schema-string)
                      :children (schemastery:schema-array
                                 (schemastery:schema-lazy
                                  (lambda () node))))))
    (let ((projected (project-config-schema node limitations)))
    ;; It terminates, and the recursion is reported rather than hidden.
    (is (equal "object" (getf projected :type)))
    (is (some (lambda (message) (search "recursive schema" message))
              (car limitations)))
    ;; The non-recursive parts still project.
    ;; A property map is string-keyed, so it is read with the JSON accessor.
    (let ((properties (getf projected :properties)))
      (is (equal "string" (getf (eikonal.harness.util.json:json-object-field properties "name") :type)))))))

(test a-shared-but-not-recursive-schema-is-projected-twice
  ;; The same leaf used in two places is not a recursion: neither is inside the other.
  (let* ((leaf (schemastery:schema-string))
         (schema (schemastery:schema-object (list :a leaf :b leaf)))
         (limitations (list nil))
         (projected (project-config-schema schema limitations)))
    (is (null (car limitations)))
    (let ((properties (getf projected :properties)))
      (is (equal "string" (getf (eikonal.harness.util.json:json-object-field properties "a") :type)))
      (is (equal "string" (getf (eikonal.harness.util.json:json-object-field properties "b") :type))))))

;;; ---------------------------------------------------------------------------
;;; Recursive definitions in a document
;;;

(defun recursive-node-schema ()
  "A tree node whose children are the same node — a recursive config type."
  (let ((node nil))
    (setf node (schemastery:schema-object
                (list :name (schemastery:schema-string)
                      :children (schemastery:schema-array
                                 (schemastery:schema-lazy
                                  (lambda () node))))))))

(test a-recursive-schema-becomes-a-named-definition
  (let* ((document (config-schema-document
                    "web"
                    (list (list :path (vector "a") :id "a" :name "recursive-plugin"
                                :native (recursive-node-schema)))
                    '()))
         (defs (getf document :$defs))
         (name (loop for (key nil) on defs by #'cddr
                     when (and (stringp key) (> (length key) 15)
                               (equal (subseq key 0 15) "recursiveConfig"))
                       return key)))
    ;; The definition exists and is self-consistent — the document's own check agrees.
    (is (not (null name)))
    (is (null (config-schema-document-problems document)))
    ;; It refers to itself through a $ref, which is what makes it recursive.
    (let ((definition (eikonal.harness.util.json:json-object-field defs name)))
      (is (equal "object" (getf definition :type)))
      (is (some (lambda (ref) (search (format nil "#/$defs/~a" name) ref))
                (eikonal.harness.boot.app-boot::%schema-refs definition))))))

(test a-projection-outside-a-document-does-not-claim-a-definition
  ;; Without a document there is nowhere to put the definition, so the walk stops with
  ;; an open object and says so rather than answering a dangling $ref.
  (let ((limitations (list nil)))
    (let ((projected (project-config-schema (recursive-node-schema) limitations)))
      (is (equal "object" (getf projected :type)))
      (is (some (lambda (message) (search "recursive schema" message))
                (car limitations))))))

;;; ---------------------------------------------------------------------------
;;; The vocabulary check
;;;

(test a-projected-document-speaks-only-known-keywords
  (let* ((document (config-schema-document
                    "web"
                    (list (list :path (vector "a") :id "a" :name "tool-bash"
                                :native (schemastery:schema-object
                                         (list :x (schemastery:schema-string)
                                               :n (schemastery:schema-number)))))
                    '()))
         (problems (config-schema-document-vocabulary-problems document)))
    (is (null problems)))

)
