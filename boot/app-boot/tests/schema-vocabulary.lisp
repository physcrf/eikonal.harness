;;;; schema-vocabulary.lisp --- the document's keyword vocabulary

(in-package #:eikonal.harness.boot.app-boot/tests)

(def-suite schema-vocabulary-suite
  :description "The JSON Schema vocabulary a configuration document may use.")

(in-suite schema-vocabulary-suite)

(test a-projected-document-speaks-only-known-keywords
  (let* ((document (config-schema-document
                    "web"
                    (list (list :path (vector "a") :id "a" :name "tool-bash"
                                :native (schemastery:schema-object
                                         (list :x (schemastery:schema-string)
                                               :n (schemastery:schema-number)))))
                    '()))
         (problems (config-schema-document-vocabulary-problems document)))
    (is (null problems))))

(test an-unknown-keyword-is-reported-with-its-path
  (let ((document (list :$defs (list "broken" (list :type "object"
                                                    :propertes '()
                                                    :properties '()))
                        :items (list :$ref "#/$defs/broken"))))
    (let ((problems (config-schema-document-vocabulary-problems document)))
      (is (= 1 (length problems)))
      (is (search "propertes is not a JSON Schema keyword" (first problems)))
      (is (search "#/$defs/broken" (first problems))))))

(test a-nested-unknown-keyword-is-found-inside-a-property-schema
  (let ((document (list :$defs (list "outer" (list :type "object"
                                                   :properties
                                                   (list "inner"
                                                         (list :type "string"
                                                               :forma "email"))))
                        :items (list :$ref "#/$defs/outer"))))
    (let ((problems (config-schema-document-vocabulary-problems document)))
      (is (= 1 (length problems)))
      (is (search "forma is not a JSON Schema keyword" (first problems)))
      ;; The path names the property it was found under.
      (is (search "properties" (first problems))))))
