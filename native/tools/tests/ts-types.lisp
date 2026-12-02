;;;; ts-types.lisp --- the TypeScript SDK projection
;;;;
;;;; One test per upstream `it' in `ts-types.spec.ts'; every case is portable.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

(test maps-every-unified-schema-construct
  (dolist (case (list (cons (list "type" "string") "string")
                      (cons (list "type" "number") "number")
                      (cons (list "type" "integer") "number")
                      (cons (list "type" "boolean") "boolean")
                      (cons (list "type" "null") "null")
                      (cons (list "type" "string" "enum" (vector "a" "b")) "\"a\" | \"b\"")
                      (cons (list "type" "number" "enum" (vector 1 2)) "1 | 2")
                      (cons (list "type" "integer" "const" 2) "2")
                      (cons (list "type" "boolean" "const" t) "true")
                      (cons (list "type" "null" "const" 'null) "null")
                      (cons (list "type" "string" "enum" (vector "a" "b") "const" "a") "\"a\"")
                      (cons (list "oneOf" (vector (list "type" "string") (list "type" "null")))
                            "string | null")
                      (cons (list "type" "array" "items" (list "type" "number")) "number[]")
                      (cons (list "type" "array" "items" (list "type" "string" "enum" (vector "x" "y")))
                            "(\"x\" | \"y\")[]")
                      (cons (list "type" "array") "JsonValue[]")
                      (cons (list "type" "object") "Record<string, JsonValue>")
                      (cons (list "type" "object" "additionalProperties" nil)
                            "Record<string, never>")
                      (cons (list "type" "object" "properties" +empty-object+)
                            "Record<string, JsonValue>")
                      (cons (list "type" "object" "properties" +empty-object+
                                  "additionalProperties" nil)
                            "Record<string, never>")
                      (cons (list "type" "object" "additionalProperties" nil
                                  "properties" (list "id" (list "type" "integer")
                                                     "label" (list "type" "string"))
                                  "required" (vector "id"))
                            (format nil "{~%  id: number;~%  label?: string;~%}"))
                      (cons +empty-object+ "JsonValue")))
    (is (string= (cdr case) (json-schema-to-ts (car case)))
        "~s rendered differently" (car case))))

(test renders-objects-with-required-optional-keys-nested-shapes-and-per-property-docs
  (let ((schema (parameter-schema-spec-to-json-schema
                 (list "path" (list "type" "string" "required" t
                                    "description" "Absolute file path")
                       "limit" (list "type" "number")
                       "opts" (list "type" "object" "additionalProperties" t
                                    "properties" (list "deep" (list "type" "boolean"
                                                                    "required" t)))))))
    (is (string= (concatenate 'string
                              "{" (string #\Newline)
                              "  /** Absolute file path */" (string #\Newline)
                              "  path: string;" (string #\Newline)
                              "  limit?: number;" (string #\Newline)
                              "  opts?: {" (string #\Newline)
                              "    deep: boolean;" (string #\Newline)
                              "  } & Record<string, JsonValue>;" (string #\Newline)
                              "} & Record<string, JsonValue>")
                 (json-schema-to-ts schema)))))

(test is-total-unsupported-or-hostile-constructs-degrade-to-unknown-never-throw
  (dolist (schema (list nil 42 "string-schema"
                        (list "oneOf" (vector (list "type" "string")))
                        (list "$ref" "#/defs/x")
                        (list "type" "object" "properties" 7)
                        (list "type" "object" "properties" (list "bad" (list "$ref" "x")))
                        (list "type" "string" "enum" (vector 1 2))
                        (list "type" "string" "enum" #())))
    (is (stringp (json-schema-to-ts schema)) "~s signalled" schema))
  (is (string= "unknown" (json-schema-to-ts (list "oneOf" #()))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "object" "properties" 7))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "object" "properties" (list "bad" (list "$ref" "x"))
                                                  "required" (vector "bad")))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "string" "enum" (vector 1 2)))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "string" "enum" #()))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "object" "properties" (list "a" (list "type" "string"))
                                                  "required" (vector 7)))))
  (is (string= "unknown" (json-schema-to-ts (list "type" "object" "properties" (list "weird" 42))))))

(test escapes-a-comment-closer-inside-a-description
  (let ((rendered (json-schema-to-ts
                   (list "type" "object"
                         "properties" (list "glob" (list "type" "string"
                                                         "description" "a pattern like packages/*/tool-*/ over here"))))))
    (is (null (search "tool-*/ over" rendered)))
    (is (not (null (search "tool-*\\/ over" rendered))))))

(test renders-a-comment-line-for-a-description-that-is-only-whitespace
  ;; The original refuses only a non-string or an empty description, so a
  ;; whitespace-only one still gets its own comment line rather than none.
  (let ((rendered (json-schema-to-ts
                   (list "type" "object"
                         "properties" (list "a" (list "type" "string"
                                                      "description" "   "))))))
    (is (not (null (search "/**  */" rendered))))))

(test renders-deeply-nested-unions
  (let ((schema (list "type" "string")))
    (dotimes (index 5000)
      (setf schema (list "oneOf" (vector schema (list "type" "null")))))
    (let ((rendered (json-schema-to-ts schema)))
      (is (eql 0 (search "string | null" rendered)))
      (is (= (length rendered) (+ 6 (* 5000 7)))))))

;;; ---------------------------------------------------------------------------
;;; The whole section
;;; ---------------------------------------------------------------------------

(defun bash-tool ()
  "The `bash' fixture: both call arguments required, one output property."
  (tool "bash" "Run a shell command."
        (parameter-schema-spec-to-json-schema
         (list "command" (list "type" "string" "required" t)
               "description" (list "type" "string" "required" t)))
        (list "type" "object" "additionalProperties" nil
              "properties" (list "exitCode" (list "type" "integer"))
              "required" (vector "exitCode"))))

(defun exotic-tool ()
  "A name that is not a bare identifier, and an array output."
  (tool "my-mcp.tool" "Exotic name."
        (parameter-schema-spec-to-json-schema +empty-object+)
        (list "type" "array" "items" (list "type" "string"))))

(test declares-every-tool-in-lexicographic-order-with-quoted-keys-for-exotic-names
  (let ((text (render-tools-sdk (list (exotic-tool) (bash-tool)))))
    (dolist (fragment (list "interface ToolArgsMap {"
                            "interface ToolOutputMap {"
                            "type ToolName = keyof ToolOutputMap"
                            "declare class ToolCallError extends Error"
                            "readonly toolName: ToolName;"
                            "declare const tools: {"
                            "type JsonValue = null | boolean | number | string"
                            "\"my-mcp.tool\":"
                            "exitCode: number;"
                            "\"my-mcp.tool\": string[];"
                            "[K in ToolName]: (args: ToolArgsMap[K]) => Promise<ToolOutputMap[K]>;"
                            "/** Run a shell command. */"
                            "erasable syntax only"
                            "rejects with `ToolCallError`"
                            "MAY overlap under `Promise.all`"
                            "lossless JSON"))
      (is (not (null (search fragment text))) "missing ~s" fragment))
    (is (not (null (index-of "bash: {" text))))
    (is (< (index-of "bash:" text) (index-of "\"my-mcp.tool\":" text)))))

(test places-each-tools-description-before-its-interface-member
  ;; The JSDoc documents the member that follows it, so the ordering matters and
  ;; not merely the presence of both fragments.
  (let* ((text (render-tools-sdk (list (bash-tool))))
         (doc (index-of "/** Run a shell command. */" text))
         (member (index-of "bash: {" text))
         (outputs (index-of "interface ToolOutputMap {" text)))
    (is (not (null doc)))
    (is (not (null member)))
    (is (< doc member))
    (is (< member outputs))))

(test names-both-required-call-arguments-not-just-the-program
  (let ((text (render-tools-sdk (list (bash-tool)))))
    (is (not (null (search "`code`" text))))
    (is (not (null (search "`description`" text))))
    (is (not (null (search "two required arguments" text))))))

(test keeps-generated-bindings-inside-a-run-code-program
  (let ((text (render-tools-sdk (list (bash-tool)))))
    (is (not (null (search "A declaration does not make its name a directly callable tool" text))))
    (is (not (null (search "only names supplied as separate tool schemas may be called directly" text))))
    (is (not (null (search "`run_code({ code: \"return await tools.bash({ command: 'pwd', description: 'Show current directory' })\"" text))))
    (is (not (null (search "Program-only SDK bindings:" text))))
    (is (null (search "The available tools:" text)))))

(test only-shows-a-bash-example-accepted-by-the-declared-binding
  (is (null (search "tools.bash(" (render-tools-sdk (list (exotic-tool))))))
  (is (not (null (search "tools.bash({ command: 'pwd' })"
                         (render-tools-sdk
                          (list (tool "bash" "Run a shell command."
                                      (parameter-schema-spec-to-json-schema
                                       (list "command" (list "type" "string" "required" t)))
                                      (list "type" "string"))))))))
  (is (null (search "tools.bash("
                    (render-tools-sdk
                     (list (tool "bash" "Run a shell command."
                                 (parameter-schema-spec-to-json-schema
                                  (list "command" (list "type" "string" "required" t)
                                        "cwd" (list "type" "string" "required" t)))
                                 (list "type" "string")))))))
  (flet ((parameters (value)
           (tool "bash" "Run a shell command." value (list "type" "string"))))
    (dolist (schema (list (list "type" "string")
                          (list "type" "object" "properties" +empty-object+)
                          (list "type" "object" "properties" (list "command" (list "type" "number")))
                          (list "type" "object" "properties" (list "command" (list "type" "string" "const" "date")))
                          (list "type" "object" "properties" (list "command" (list "type" "string" "enum" (vector "date"))))
                          (list "type" "object"
                                "properties" (list "command" (list "type" "string")
                                                   "description" (list "type" "number"))
                                "required" (vector "command" "description"))))
      (is (null (search "tools.bash(" (render-tools-sdk (list (parameters schema)))))
          "~s produced an example" schema))
    (is (not (null (search "tools.bash({ command: 'pwd' })"
                           (render-tools-sdk
                            (list (parameters
                                   (list "type" "object"
                                         "properties" (list "command" (list "type" "string"
                                                                            "const" "pwd"
                                                                            "enum" (vector "pwd")))))))))))))

(test is-deterministic-same-tool-set-byte-identical-text-regardless-of-input-order
  (is (string= (render-tools-sdk (list (bash-tool) (exotic-tool)))
               (render-tools-sdk (list (exotic-tool) (bash-tool)))))
  (is (string= (render-tools-sdk (list (bash-tool) (bash-tool)))
               (render-tools-sdk (list (bash-tool) (bash-tool))))))

(test renders-an-empty-declaration-for-an-empty-tool-set
  (let ((text (render-tools-sdk '())))
    (is (not (null (search "interface ToolArgsMap {}" text))))
    (is (not (null (search "interface ToolOutputMap {}" text))))))
(test the-sdk-contract-names-a-function-body-or-a-program-by-format
  ;; The default is the erasable function body.
  (let ((text (render-tools-sdk (list (bash-tool)))))
    (is (search "the body of an async TypeScript function" text))
    (is (search "Emit results with `return`" text))
    (is (search "return await tools.bash" text)))
  (let ((text (render-tools-sdk (list (bash-tool)) :program-format :repl)))
    (is (search "`code`, the program to execute" text))
    (is (search "Only values emitted as program output enter the conversation." text))
    (is (search "console.log(await tools.bash" text))
    ;; A REPL has no `return` position to describe.
    (is (null (search "Emit results with `return`" text))))
  ;; A script has none either, and is described as a program rather than a body.
  (let ((text (render-tools-sdk (list (bash-tool)) :program-format :script)))
    (is (search "`code`, the program to execute" text))
    (is (search "Only values emitted as program output enter the conversation." text))
    (is (null (search "the body of an async TypeScript function" text)))
    (is (null (search "Emit results with `return`" text)))))
