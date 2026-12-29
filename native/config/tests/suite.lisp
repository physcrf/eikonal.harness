;;;; suite.lisp --- the configuration object's checks

(in-package #:eikonal.harness.native.config/tests)

(def-suite config-suite
  :description "Typed configuration: defaults, validation, and refusals.")

(in-suite config-suite)

(defconfig sample-config
  ((max-items :type :positive-integer :default 3
              :documentation "How many items a call may keep.")
   (store-path :type :string :default "todos.json"
               :documentation "Where the list is kept.")
   (label :type :string :required t :documentation "A required name.")))

(defconfig member-config
  ((mode :type (:member "quiet" "loud") :default "quiet"
         :documentation "One value of a closed set.")
   (label :type :string :documentation "An optional label.")))

(defconfig projected-config
  ((bounded :type :number :default 5
            :schema (schema-default (schema-min (schema-number) 1) 5)
            :documentation "A bounded number.")
   (private :type t :default nil
            :schema :none
            :documentation "A field no native schema consumer sees.")))

(test defaults-fill-an-empty-plist
  (let ((config (make-sample-config '(:label "ops"))))
    (is (= 3 (sample-config-max-items config)))
    (is (string= "todos.json" (sample-config-store-path config)))
    (is (string= "ops" (sample-config-label config)))))

(test stated-values-win
  (let ((config (make-sample-config '(:max-items 9 :store-path "x.json" :label "ops"))))
    (is (= 9 (sample-config-max-items config)))
    (is (string= "x.json" (sample-config-store-path config)))))

(test keys-match-by-name-not-by-symbol-identity
  ;; The composition may write keywords; the macro's plists are often symbols.
  (let ((config (make-sample-config '(max-items 4 label "ops"))))
    (is (= 4 (sample-config-max-items config)))))

(test a-required-field-is-mandatory
  (signals config-missing-field (make-sample-config '(:max-items 1))))

(test an-unknown-field-is-refused
  (signals config-unknown-field (make-sample-config '(:label "ops" :nope 1))))

(test a-wrong-type-is-refused-with-the-field-named
  (handler-case (make-sample-config '(:label 42))
    (config-type-error (condition)
      (is (eq 'label (config-type-error-field condition)))
      (is (equal 42 (config-type-error-value condition))))
    (:no-error (&rest values)
      (declare (ignore values))
      (fail "expected a config-type-error"))))

(test a-positive-integer-field-refuses-zero
  (signals config-type-error (make-sample-config '(:label "ops" :max-items 0))))

(test error-reports-name-the-offending-field
  (handler-case (make-sample-config '(:label 42))
    (config-type-error (condition)
      (is (search "label" (princ-to-string condition)))
      (is (search "42" (princ-to-string condition))))
    (:no-error (&rest values)
      (declare (ignore values))
      (fail "expected a config-type-error")))
  (handler-case (make-sample-config '(:max-items 1))
    (config-missing-field (condition)
      (is (search "label" (princ-to-string condition))))
    (:no-error (&rest values)
      (declare (ignore values))
      (fail "expected a config-missing-field")))
  (handler-case (make-sample-config '(:label "ops" :nope 1))
    (config-unknown-field (condition)
      (is (search "nope" (princ-to-string condition))))
    (:no-error (&rest values)
      (declare (ignore values))
      (fail "expected a config-unknown-field"))))

(test the-schema-object-is-inspectable
  (let* ((schema sample-config-schema)
         (fields (config-schema-fields schema)))
    (is (eq 'sample-config (config-schema-name schema)))
    (is (= 3 (length fields)))
    (is (equal '(max-items store-path label)
               (mapcar #'config-field-name fields)))))

(test the-native-schema-projects-the-typed-fields
  (let* ((schema (config-schema->schema sample-config-schema))
         (fields (schema-dict-entries schema)))
    (is (schema-p schema))
    (is (eq :object (schema-type schema)))
    (is (eq :number (schema-type (getf fields :max-items))))
    (is (eql 1 (getf (schema-meta (getf fields :max-items)) :min)))
    (is (eql 1 (getf (schema-meta (getf fields :max-items)) :step)))
    (is (eq :string (schema-type (getf fields :store-path))))
    (multiple-value-bind (value issues) (schema-validate schema '(:label "ops"))
      (is (null issues))
      (is (= 3 (getf value :max-items)))
      (is (string= "todos.json" (getf value :store-path)))
      (is (string= "ops" (getf value :label))))
    ;; The required field stays required, and a default is applied only when
    ;; the field states one.
    (multiple-value-bind (value issues) (schema-validate schema '())
      (declare (ignore value))
      (is (not (null issues))))))

(test a-member-type-becomes-a-union-of-constants
  (let* ((schema (config-schema->schema member-config-schema))
         (mode (getf (schema-dict-entries schema) :mode)))
    (is (eq :union (schema-type mode)))
    (multiple-value-bind (value issues) (schema-validate schema '(:mode "loud"))
      (is (null issues))
      (is (string= "loud" (getf value :mode))))
    (multiple-value-bind (value issues) (schema-validate schema '())
      (is (null issues))
      (is (string= "quiet" (getf value :mode))))
    (multiple-value-bind (value issues) (schema-validate schema '(:mode "medium"))
      (declare (ignore value))
      (is (not (null issues))))))

(test defconfig-projects-its-native-schema
  (is (schema-p sample-config-native-schema))
  (multiple-value-bind (value issues)
      (schema-validate sample-config-native-schema '(:label "ops"))
    (is (null issues))
    (is (= 3 (getf value :max-items)))
    (is (string= "todos.json" (getf value :store-path)))))

(test a-slot-schema-overrides-the-derived-projection
  (let* ((schema projected-config-native-schema)
         (fields (schema-dict-entries schema)))
    (is (eq :number (schema-type (getf fields :bounded))))
    (is (eql 1 (getf (schema-meta (getf fields :bounded)) :min)))
    (is (not (member :private fields)))
    ;; The override changes only the native projection; typed validation still
    ;; reads :TYPE, :DEFAULT, and :REQUIRED.
    (is (= 5 (projected-config-bounded (make-projected-config '()))))
    (signals config-type-error
      (make-projected-config '(:bounded "x")))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests config-suite "Typed configuration objects")
