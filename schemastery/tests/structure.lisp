;;;; structure.lisp --- inference, extension, reporting, and the schema walks

(in-package #:schemastery/tests)

(in-suite schemastery-suite)

(test schema-from-infers-a-schema
  (is (eq :any (schema-type (schema-from nil))))
  (is (eq :const (schema-type (schema-from "s"))))
  (is (getf (schema-meta (schema-from "s")) :required))
  (is (eq :const (schema-type (schema-from 5))))
  (is (eq :const (schema-type (schema-from t))))
  (let ((schema (schema-string)))
    (is (eq schema (schema-from schema))))
  ;; the primitive constructor names pick the built-in kinds
  (is (eq :string (schema-type (schema-from 'string))))
  (is (eq :number (schema-type (schema-from 'number))))
  (is (eq :function (schema-type (schema-from 'function))))
  ;; any other symbol is read as a class name
  (is (eq :is (schema-type (schema-from 'integer))))
  (signals error (schema-from (make-hash-table))))

(test schema-extend-opens-the-type-set
  ;; a custom type registers through the same door the built-ins use, and one
  ;; without a formatter renders as SCHEMA<TYPE>
  (schema-extend :always-seven
                 (lambda (data schema options strict)
                   (declare (ignore data schema options strict))
                   (values 7 nil)))
  (let ((schema (make-schema :type :always-seven)))
    (is (= 7 (funcall schema :anything)))
    (is (string= "Schema<always-seven>" (schema-to-string schema)))
    ;; an unknown type is an error rather than a passthrough
    (signals validation-error (funcall (make-schema :type :no-such-type) 1))))

(test the-schema-call-validates-and-returns-the-output
  ;; calling a schema is the whole protocol: it resolves and yields the
  ;; normalized value
  (is (= 5 (funcall (schema-number) 5)))
  (is (equal '(:a 1) (funcall (schema-object (list :a (schema-number))) (list :a 1)))))

(test schema-copy-is-a-distinct-node
  (let* ((base (schema-number))
         (copy (schema-copy base)))
    (is (/= (schema-uid base) (schema-uid copy)))
    (is (eq (schema-type base) (schema-type copy)))
    (is (= 5 (funcall copy 5)))
    ;; the copy is callable in its own right, not an alias of the base
    (is (not (eq base copy)))))

(test schema-validate-reports-issues-for-cordis
  (multiple-value-bind (value issues) (schema-validate (schema-number) 5)
    (is (= 5 value))
    (is (null issues)))
  (multiple-value-bind (value issues) (schema-validate (schema-number) "x")
    (is (null value))
    (is (= 1 (length issues)))
    (is (string= "expected number but got x" (first (first issues))))
    (is (null (second (first issues)))))
  ;; a nested failure carries both the prefixed message and the raw path
  (multiple-value-bind (value issues)
      (schema-validate (schema-object (list :a (schema-array (schema-number))))
                       (list :a (vector 1 "x")))
    (is (null value))
    (is (= 1 (length issues)))
    (is (string= "$.a[1] expected number but got x" (first (first issues))))
    (is (equal '(:a 1) (second (first issues))))))

(test schema-validate-lets-other-failures-through
  ;; the original answers with issues only for its own ValidationError and
  ;; rethrows anything else, so a broken pattern is a bug rather than a bad
  ;; configuration
  (signals error (schema-validate (schema-pattern (schema-string) "[") "x")))

(test type-strings-render-the-shape
  (is (string= "string" (schema-to-string (schema-string))))
  (is (string= "number" (schema-to-string (schema-number))))
  (is (string= "any" (schema-to-string (schema-any))))
  (is (string= "never" (schema-to-string (schema-never))))
  (is (string= "\"s\"" (schema-to-string (schema-const "s"))))
  (is (string= "string[]" (schema-to-string (schema-array (schema-string)))))
  (is (string= "{ port?: number, host: string }"
               (schema-to-string
                (schema-object (list :port (schema-default (schema-number) 8080)
                                     :host (schema-required (schema-string)))))))
  (is (string= "{}" (schema-to-string (schema-object '()))))
  (is (string= "string | number"
               (schema-to-string (schema-union (list (schema-string) (schema-number))))))
  ;; a union nested inside another type string parenthesizes itself
  (is (string= "(string | number)[]"
               (schema-to-string
                (schema-array (schema-union (list (schema-string) (schema-number)))))))
  (is (string= "[number, string]"
               (schema-to-string (schema-tuple (list (schema-number) (schema-string))))))
  ;; the dict key schema defaults to a symbol check, a plist's keys being
  ;; symbols where a JavaScript object's are always strings
  (is (string= "{ [key: symbol]: number }"
               (schema-to-string (schema-dict (schema-number)))))
  (is (string= "integer" (schema-to-string (schema-is 'integer))))
  (is (string= "Schema<lazy>"
               (schema-to-string (schema-lazy (lambda () (schema-string)))))))

(test builders-copy-and-leave-the-base-alone
  (let* ((base (schema-number))
         (described (schema-description base "n"))
         (bounded (schema-max described 10)))
    (is (null (getf (schema-meta base) :description)))
    (is (string= "n" (getf (schema-meta described) :description)))
    (is (null (getf (schema-meta described) :max)))
    (is (= 10 (getf (schema-meta bounded) :max)))
    (is (/= (schema-uid base) (schema-uid described)))))

(test every-meta-builder-writes-its-own-key
  (let* ((schema (schema-max (schema-string) 9))
         (schema (schema-min schema 1))
         (schema (schema-step schema 2))
         (schema (schema-role schema "slider" (list :unit "%")))
         (schema (schema-comment schema "c"))
         (schema (schema-link schema "http://x"))
         (schema (schema-loose schema nil))
         (schema (schema-hidden schema nil))
         (schema (schema-disabled schema nil))
         (schema (schema-collapse schema nil))
         (schema (schema-deprecated schema))
         (schema (schema-experimental schema))
         (schema (schema-extra schema :custom 1)))
    (let ((meta (schema-meta schema)))
      (is (= 9 (getf meta :max)))
      (is (= 1 (getf meta :min)))
      (is (= 2 (getf meta :step)))
      (is (string= "slider" (getf meta :role)))
      (is (equal '(:unit "%") (getf meta :extra)))
      (is (string= "c" (getf meta :comment)))
      (is (string= "http://x" (getf meta :link)))
      (is (null (getf meta :loose)))
      (is (null (getf meta :hidden)))
      (is (null (getf meta :disabled)))
      (is (null (getf meta :collapse)))
      (is (= 1 (getf meta :custom)))
      (is (= 2 (length (getf meta :badges)))))))

(test badges-do-not-leak-into-the-base
  ;; the original pushes into the badge list the base also holds, so its
  ;; deprecated leaves a badge on the schema it was derived from; the copy here
  ;; takes its own list
  (let* ((base (schema-string))
         (marked (schema-deprecated base)))
    (is (null (getf (schema-meta base) :badges)))
    (is (equal '(("deprecated" . "danger"))
               (loop for badge in (getf (schema-meta marked) :badges)
                     collect (cons (getf badge :text) (getf badge :type)))))
    (schema-experimental marked)
    (is (= 1 (length (getf (schema-meta marked) :badges))))))

(test set-and-push-mutate-the-schema-they-are-called-on
  (let ((schema (schema-object (list :a (schema-number)))))
    (is (eq schema (schema-set schema :b (schema-string))))
    (is (equal '(:a :b)
               (loop for (key) on (schema-dict-entries schema) by #'cddr collect key)))
    (is (equal '(:a 1 :b "s") (funcall schema (list :a 1 :b "s")))))
  (let ((schema (schema-union (list (schema-string)))))
    (is (eq schema (schema-push schema (schema-number))))
    (is (= 5 (funcall schema 5)))))

(test simplify-strips-what-matches-the-default
  ;; a value equal to its default reduces to nothing
  (is (null (schema-simplify (schema-default (schema-number) 8080) 8080)))
  (is (= 9 (schema-simplify (schema-default (schema-number) 8080) 9)))
  ;; an object entry that reduces to nothing is dropped, and one that does not
  ;; is kept
  (let ((schema (schema-object (list :a (schema-default (schema-number) 1)
                                     :b (schema-default (schema-number) 2)))))
    (is (equal '(:b 3) (schema-simplify schema (list :a 1 :b 3)))))
  ;; a dict keeps its entries, having no declared key set to fall back on, so an
  ;; entry whose value collapses stays as a hole rather than disappearing
  (let ((schema (schema-dict (schema-default (schema-number) 1))))
    (is (equal '(:x nil) (schema-simplify schema (list :x 1))))
    (is (equal '(:x 5) (schema-simplify schema (list :x 5)))))
  ;; an array simplifies element-wise, and an element that reduces to nothing
  ;; leaves a hole rather than being dropped
  (is (equalp #(1 nil)
              (schema-simplify (schema-array (schema-default (schema-number) 0))
                               #(1 0))))
  ;; a union hands the decision to whichever member accepts the value
  (is (= 9 (schema-simplify (schema-union (list (schema-default (schema-number) 8080)))
                            9))))

(test an-explicit-false-is-a-value-not-an-omission
  ;; A declared default is substituted for a member the data does not hold.  This
  ;; model spells the boolean `false' as NIL, and a member read out of a plist with
  ;; GETF answers NIL for an absent member too, so a member the data *does* hold
  ;; with that value was read as an omission and answered the default instead — a
  ;; deployment that turned a flag off got it on.
  (let ((schema (schema-object (list :flag (schema-default (schema-boolean) t)))))
    (is (null (getf (schema-resolve (list :flag nil) schema) :flag)))
    (is (eq t (getf (schema-resolve '() schema) :flag))))
  ;; The same reading for an array element: an index inside the vector is held, so
  ;; an element that is `false' is a value rather than the inner default's omission.
  (let ((schema (schema-array (schema-default (schema-boolean) t))))
    (is (equalp #(nil) (schema-resolve (vector nil) schema)))))

(test i18n-merges-locale-descriptions
  (let* ((schema (schema-description
                  (schema-object (list :host (schema-description (schema-string) "host")))
                  "top"))
         (localized (schema-i18n schema (list :zh (list :$description "顶层"
                                                        :host "主机")))))
    ;; a plain string becomes the default locale's text
    (is (equal '("" "top" :zh "顶层") (getf (schema-meta localized) :description)))
    ;; a property takes its own key out of the locale's message
    (is (equal '("" "host" :zh "主机")
               (getf (schema-meta (cosmokit:plist-value (schema-dict-entries localized)
                                                        :host))
                     :description)))
    ;; and the base keeps what it had
    (is (string= "top" (getf (schema-meta schema) :description)))))

(test i18n-reads-the-reserved-message-keys
  (let ((localized (schema-i18n
                    (schema-description (schema-object (list :a (schema-string))) "top")
                    (list :zh (list :$desc "描述")))))
    (is (equal '("" "top" :zh "描述") (getf (schema-meta localized) :description)))))

(test to-json-records-each-node-once
  (let* ((shared (schema-number))
         (schema (schema-object (list :a shared :b shared))))
    (let* ((result (schema-to-json schema))
           (uid (getf result :uid))
           (refs (getf result :refs)))
      (is (= uid (schema-uid schema)))
      ;; the outermost node reports itself and the nodes beneath it
      (is (= 2 (length refs)))
      ;; the shared schema is written once however many paths reach it
      (is (= 1 (count (schema-uid shared) refs :key #'car)))
      ;; and both fields stand for it by uid
      (let ((entries (getf (cdr (assoc uid refs)) :dict)))
        (is (= (schema-uid shared) (getf entries :a)))
        (is (= (schema-uid shared) (getf entries :b)))))))

(test to-json-terminates-on-a-schema-that-reaches-itself
  ;; recording a node before walking its fields is what makes this end, the
  ;; same reason the original keeps a refs table
  (let ((schema (schema-object (list :a (schema-number)))))
    (schema-set schema :self schema)
    (let* ((result (schema-to-json schema))
           (uid (getf result :uid))
           (refs (getf result :refs)))
      ;; the object and the number it declares
      (is (= 2 (length refs)))
      ;; the object's own entry for itself points back at its uid instead of
      ;; being walked again
      (is (= uid (getf (getf (cdr (assoc uid refs)) :dict) :self))))))

(test to-json-renders-functions-as-text
  ;; a function does not survive being written down, so the two fields that hold
  ;; one render as text
  (let* ((schema (schema-transform (schema-number) (lambda (value) value) t))
         (data (cdr (assoc (schema-uid schema)
                           (getf (schema-to-json schema) :refs)))))
    (is (stringp (getf data :callback)))
    (is (eq :transform (getf data :type)))
    (is (eq t (getf data :preserve)))))

(test prints-and-describes-a-schema
  "The printer names the type a settings error would name; describe adds flags."
  (let* ((schema (schema-string))
         (printed (princ-to-string schema))
         (described (with-output-to-string (stream) (describe schema stream))))
    (is (search "string" (string-downcase printed)))
    (is (search "type: string" described))
    (is (search "required: NIL" described))))
