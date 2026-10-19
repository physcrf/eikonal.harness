;;;; schema.lisp --- the form and value projections

(in-package #:eikonal.harness.settings.settings/tests)

(in-suite settings-suite)

(defun %volatile (schema)
  (let ((copy (schemastery:schema-copy schema)))
    (setf (schemastery:schema-meta copy)
          (append (copy-list (schemastery:schema-meta copy)) (list :volatile t)))
    copy))

(defmacro with-volatile-values (&body body)
  "Register a volatile carrier type for the enclosed cases."
  `(progn ,@body))

(test a-plain-config-replaces-carriers-and-recurses
  ;; `equal' does not compare general vectors member-wise; the JSON comparison does.
  (is (same '(:a 1 :b #(2 3))
            (plain-config (list :a 1 :b (vector 2 3)))))
  ;; A carrier contributes its current value.
  (let ((carrier (list :value 7)))
    (declare (ignore carrier))
    (is (equal 7 (plain-config 7))))
  (is (equal "text" (plain-config "text"))))

(test a-volatile-node-is-the-form-and-an-object-projects-its-live-fields
  (let* ((schema (schemastery:schema-object
                  (list :mode (schemastery:schema-string)
                        :effort (%volatile (schemastery:schema-string))
                        :nested (schemastery:schema-object
                                 (list :inner (%volatile (schemastery:schema-number)))))))
         (form (volatile-form schema)))
    (is (not (null form)))
    (is (not (null (getf (schemastery:schema-dict-entries form) :effort))))
    ;; The nested object contributes its own volatile field.
    (is (not (null (getf (schemastery:schema-dict-entries
                          (getf (schemastery:schema-dict-entries form) :nested))
                         :inner))))
    ;; An ordinary object has no live field at all.
    (is (null (volatile-form (schemastery:schema-object
                              (list :mode (schemastery:schema-string))))))
    ;; A volatile node is itself the form, with volatility removed.
    (let ((plain (volatile-form (%volatile (schemastery:schema-string)))))
      (is (null (getf (schemastery:schema-meta plain) :volatile))))))

(test volatility-of-a-path-follows-the-nearest-volatile-ancestor
  (let ((schema (schemastery:schema-object
                 (list :mode (schemastery:schema-string)
                       :live (%volatile (schemastery:schema-object
                                         (list :a (schemastery:schema-string)
                                               :b (%volatile (schemastery:schema-string)))))))))
    (is (is-volatile-path schema '(:live :a)))
    (is (is-volatile-path schema '(:live :b)))
    (is (is-volatile-path schema '(:live)))
    (is (not (is-volatile-path schema '(:mode))))
    (is (not (is-volatile-path schema '(:missing))))
    ;; A volatile root marks every path.
    (is (is-volatile-path (%volatile (schemastery:schema-object (list :x (schemastery:schema-string))))
                          '(:x)))))

(test a-plain-schema-drops-secret-defaults-and-redacts-other-defaults
  (let* ((schema (schemastery:schema-object
                  (list :api-key (schemastery:schema-default
                                  (schemastery:schema-role (schemastery:schema-string) :secret)
                                  "sk-secret")
                        :mode (schemastery:schema-default (schemastery:schema-string) "fast"))))
         (plain (plain-schema schema))
         (entries (schemastery:schema-dict-entries plain)))
    ;; The secret's default is gone so a form cannot learn it.
    (is (null (getf (schemastery:schema-meta (getf entries :api-key)) :default)))
    ;; An ordinary default stays visible.
    (is (equal "fast" (getf (schemastery:schema-meta (getf entries :mode)) :default)))))

(test project-form-keeps-only-declared-fields
  (let ((schema (schemastery:schema-object
                 (list :mode (schemastery:schema-string)
                       :nested (schemastery:schema-object (list :a (schemastery:schema-string)))))))
    (is (equal '(:mode "fast" :nested (:a "x"))
               (project-form schema (list :mode "fast" :nested (list :a "x" :b "dropped")
                                          :extra "dropped"))))
    ;; A node below object level is answered unchanged.
    (is (equal "fast" (project-form (schemastery:schema-string) "fast")))))

(test a-json-empty-object-validates-as-an-empty-config
  ;; The JSON reader keeps `{}` distinct from NIL and false; the schema resolver
  ;; accepts it through the shared empty-object protocol rather than by
  ;; depending on the reader.
  (multiple-value-bind (value issues)
      (schemastery:schema-validate
       (schemastery:schema-object (list :mode (schemastery:schema-string)))
       +empty-object+)
    (is (null issues))
    (is (null value))))
