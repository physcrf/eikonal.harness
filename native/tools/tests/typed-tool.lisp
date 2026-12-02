;;;; typed-tool.lisp --- the typed tool / typed arguments protocol
;;;;
;;;; The first half of slice 1 (docs/tools-slice-plan.md): DEFINE-TOOL's typed
;;;; shape emits classes, a decoder, and an EXECUTE-TOOL method; the definition
;;;; codec must answer the same wire plist the hand-written shape does.  The
;;;; registry itself is deliberately not exercised here -- stage A keeps it on the
;;;; plist boundary.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; The fixtures
;;; ---------------------------------------------------------------------------

(defun %echo-output ()
  "An output contract wide enough for the echo fixtures."
  (list :schema (list "type" "json")
        :render (lambda (arguments value)
                  (declare (ignore arguments))
                  value)))

(define-tool typed-echo
    (:name "typed_echo"
     :description "Echo the typed arguments."
     :slots ((label)))
  ((text string :required t :description "The text to echo.")
   (times integer :default 1 :description "How many times."))
  (list :echo (typed-echo-args-text args)
        :times (typed-echo-args-times args)
        :times-present (typed-echo-args-times-present-p args)
        :label (typed-echo-tool-label tool)))

(define-tool typed-wire
    (:name "typed_wire"
     :description "Read a parameter whose wire name differs from its slot.")
  ((file-path string :required t :wire "file_path"))
  (typed-wire-args-file-path args))

(define-tool typed-none
    (:name "typed_none"
     :description "A tool with no parameters.")
  ()
  :ok)

;;; ---------------------------------------------------------------------------
;;; The parameter projection
;;; ---------------------------------------------------------------------------

(test typed-parameters-compile-to-the-hand-written-schema
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (definition (tool-definition-plist tool))
         (expected
           (parameter-schema-spec-to-json-schema
            (list "text" (list "type" "string" "required" t
                               "description" "The text to echo.")
                  "times" (list "type" "integer" "default" 1
                                "description" "How many times.")))))
    (is (same expected (field definition "parameters")))))

(test typed-wire-name-and-required-compile
  (let* ((tool (make-typed-wire-tool :output (%echo-output)))
         (definition (tool-definition-plist tool))
         (expected
           (parameter-schema-spec-to-json-schema
            (list "file_path" (list "type" "string" "required" t)))))
    (is (same expected (field definition "parameters")))))

;;; ---------------------------------------------------------------------------
;;; Decoding and dispatch
;;; ---------------------------------------------------------------------------

(test typed-execute-decodes-slots-and-default
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (execute (field (tool-definition-plist tool) "execute"))
         (result (funcall execute (list "text" "hi") nil)))
    (is (equal '(:echo "hi" :times 1 :times-present nil :label "L") result))))

(test typed-execute-keeps-a-stated-false-distinct-from-an-omission
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (execute (field (tool-definition-plist tool) "execute"))
         (result (funcall execute (list "text" "hi" "times" 0) nil)))
    (is (equal '(:echo "hi" :times 0 :times-present t :label "L") result))))

(test typed-execute-uses-the-wire-name
  (let* ((tool (make-typed-wire-tool :output (%echo-output)))
         (execute (field (tool-definition-plist tool) "execute")))
    (is (equal "a/b" (funcall execute (list "file_path" "a/b") nil)))))

(test typed-execute-validates-against-the-parameter-schema
  "A declared parameter type is enforced before the body runs.

The generated decoder checks presence, not type, so without this the INTEGER
`times' and the STRING `text' would reach the body holding whatever the model
sent.  The wrapper validates the wire arguments against the same schema the
model was shown."
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (execute (field (tool-definition-plist tool) "execute")))
    (dolist (arguments (list (list "text" 42)
                             (list "text" "hi" "times" "many")))
      (let ((condition (signalled-condition
                        (lambda () (funcall execute arguments nil)))))
        (is (typep condition 'tool-args-error))
        (is (string= "INVALID_ARGS" (harness.error.code condition)))))
    (is (equal '(:echo "hi" :times 2 :times-present t :label "L")
               (funcall execute (list "text" "hi" "times" 2) nil)))))

;;; ---------------------------------------------------------------------------
;;; The compiled argument predicate
;;; ---------------------------------------------------------------------------

(test typed-tools-carry-a-compiled-argument-predicate
  "One author spec generates both the schema and a fast predicate over the wire."
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (validator (eikonal.harness.native.tools::%typed-tool-args-validator tool)))
    (is (functionp validator))
    (is (funcall validator (list "text" "hi")))
    (is (funcall validator (list "text" "hi" "times" 2)))
    (is (not (funcall validator (list "text" 42))))
    (is (not (funcall validator (list "text" "hi" "times" "many"))))
    (is (not (funcall validator (list))))
    (is (not (funcall validator (vector "text" "hi"))))))

(test a-runtime-parameter-override-disables-the-compiled-predicate
  "A constructor that replaces :PARAMETERS has no predicate for the new shape."
  (let* ((tool (make-typed-echo-tool
                :output (%echo-output)
                :label "L"
                :parameters (list "text" (list "type" "string" "required" t)))))
    (is (null (eikonal.harness.native.tools::%typed-tool-args-validator tool)))
    (let ((execute (field (tool-definition-plist tool) "execute")))
      (is (equal '(:echo "hi" :times 1 :times-present nil :label "L")
                 (funcall execute (list "text" "hi") nil))))))

(define-tool typed-collection
    (:name "typed_collection"
     :description "Exercise enum and array predicates.")
  ((mode (enum "fast" "full") :required t)
   (tags (array string) :required t))
  (list :mode (typed-collection-args-mode args)
        :tags (typed-collection-args-tags args)))

(test the-compiled-predicate-covers-enum-and-array
  (let* ((tool (make-typed-collection-tool :output (%echo-output)))
         (validator (eikonal.harness.native.tools::%typed-tool-args-validator tool)))
    (is (funcall validator (list "mode" "fast" "tags" #("a" "b"))))
    (is (not (funcall validator (list "mode" "bogus" "tags" #("a")))))
    (is (not (funcall validator (list "mode" "fast" "tags" '("a")))))
    (is (not (funcall validator (list "mode" "fast"))))))

;;; ---------------------------------------------------------------------------
;;; The boundary stays a plist
;;; ---------------------------------------------------------------------------

(test typed-tool-with-no-parameters-uses-the-empty-object
  (let* ((tool (make-typed-none-tool :output (%echo-output)))
         (definition (tool-definition-plist tool))
         (execute (field definition "execute")))
    (is (same (parameter-schema-spec-to-json-schema +empty-object+)
              (field definition "parameters")))
    (is (eq :ok (funcall execute +empty-object+ nil)))))

(test typed-tool-constructor-can-override-description-and-parameters
  (let* ((tool (make-typed-echo-tool
                :output (%echo-output)
                :label "L"
                :description "Overridden."
                :parameters (list "text" (list "type" "string" "required" t))))
         (definition (tool-definition-plist tool))
         (execute (field definition "execute")))
    (is (equal "Overridden." (field definition "description")))
    (is (same (parameter-schema-spec-to-json-schema
               (list "text" (list "type" "string" "required" t)))
              (field definition "parameters")))
    (is (equal '(:echo "hi" :times 1 :times-present nil :label "L")
               (funcall execute (list "text" "hi") nil)))))

(test typed-tool-constructor-can-override-the-name
  "The wire name is a constructor override, for a tool whose name is resolved at
activation (the subagent delegation tool's provider and preset decide it)."
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"
                                     :name "renamed_echo"))
         (definition (tool-definition-plist tool)))
    (is (equal "renamed_echo" (eikonal.harness.native.tools:tool-name tool)))
    (is (equal "renamed_echo" (field definition "name")))))

(test typed-tool-constructor-can-override-a-parameter-description
  (let* ((tool (make-typed-echo-tool
                :output (%echo-output)
                :label "L"
                :parameter-descriptions (list "times" "How many times, configured.")))
         (parameters (field (tool-definition-plist tool) "parameters"))
         (times (second (member "times" (field parameters "properties")
                                :test #'equal))))
    (is (equal "How many times, configured." (field times "description")))
    (is (equal "The text to echo." (field
                                    (second (member "text"
                                                    (field parameters "properties")
                                                    :test #'equal))
                                    "description")))))

(test tool-definition-plist-passes-a-plist-through
  (let ((definition (list "name" "plain")))
    (is (eq definition (tool-definition-plist definition)))))

(test tool-definition-plist-caches-the-definition
  (let* ((tool (make-typed-echo-tool :output (%echo-output) :label "L"))
         (first (tool-definition-plist tool)))
    (is (eq first (tool-definition-plist tool)))))
