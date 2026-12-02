;;;; defconfig.lisp --- the resolved-view macro

(in-package #:eikonal.harness.native.settings/tests)

(in-suite settings-suite)

(defconfig-view test-view
    (:documentation "A test-only resolved view."
     :schema +test-view-schema+)
  (name :type :string :required t)
  (count :type :number :min 1 :max 10 :step 1 :schema-default 3)
  (note :schema :none))

(defconfig-view keyed-view
    (:documentation "A test-only view whose wire key differs from its slot.")
  (display-name :key :name))

(defconfig-view defaulted-view
    (:documentation "A test-only view with defaults on both slot kinds.")
  (flag :type :boolean :default t)
  (label :type :string :default "fallback"))

(test defconfig-remaps-a-wire-key
  (let ((view (make-keyed-view (list :name "shown"))))
    (is (equal "shown" (keyed-view-display-name view)))))

(test defconfig-reads-a-wire-plist-into-a-view
  (let ((view (make-test-view (list :name "n" :count 5 :note "x"))))
    (is (test-view-p view))
    (is (equal "n" (test-view-name view)))
    (is (= 5 (test-view-count view)))
    (is (equal "x" (test-view-note view)))
    (is (eq view (make-test-view view)))))

(test defconfig-view-does-not-apply-schema-defaults
  ;; The view reports what the object states; the schema applies defaults before
  ;; a view is built, so an absent :COUNT stays NIL here.
  (let ((view (make-test-view nil)))
    (is (test-view-p view))
    (is (null (test-view-name view)))
    (is (null (test-view-count view)))
    (is (null (test-view-note view)))))

(test defconfig-builds-the-schema-from-the-same-slots
  (let ((schema +test-view-schema+))
    (multiple-value-bind (value issues) (schemastery:schema-validate schema nil)
      (is (not (null issues)))
      (is (null value)))
    (multiple-value-bind (value issues)
        (schemastery:schema-validate schema (list :name "n"))
      (is (null issues))
      (is (equal "n" (getf value :NAME)))
      (is (= 3 (getf value :COUNT)))
      ;; :SCHEMA :NONE keeps the view-only slot out of the schema.
      (is (null (getf value :NOTE))))
    (multiple-value-bind (value issues)
        (schemastery:schema-validate schema (list :name "n" :count 20))
      (is (null value))
      (is (not (null issues))))))

(test defconfig-keeps-a-stated-false-over-the-default
  ;; The constructor used to answer `(or value default)', so an explicit JSON
  ;; false (NIL here) took the default and a boolean could never be turned off.
  (let ((view (make-defaulted-view (list :flag nil :label "stated"))))
    (is (null (defaulted-view-flag view)))
    (is (equal "stated" (defaulted-view-label view))))
  ;; An absent field still takes the default.
  (let ((view (make-defaulted-view nil)))
    (is (eq t (defaulted-view-flag view)))
    (is (equal "fallback" (defaulted-view-label view)))))
