;;;; py-types.lisp --- the Python SDK projection
;;;;
;;;; One test per upstream `it' in `py-types.spec.ts' that has a counterpart here.
;;;; The dropped case and the three rewritten shapes are named where they stood.

(in-package #:dsh.core.tools/tests)

(in-suite tools-suite)

(defun py-bash ()
  (tool "bash" "Run a shell command."
        (parameter-schema-spec-to-json-schema (list "command" (list "type" "string" "required" t)))
        (list "type" "string")))

(defun py-exotic ()
  (tool "my-mcp.tool" "Exotic name."
        (parameter-schema-spec-to-json-schema +empty-object+)
        (list "type" "string")))

(defun py-reserved ()
  (tool "class" "Uses a reserved Python word."
        (parameter-schema-spec-to-json-schema +empty-object+)
        (list "type" "string")))

(defun has (fragment text)
  "Whether FRAGMENT appears in TEXT, which is what `toContain' asks."
  (not (null (search fragment text))))

(defun lacks (fragment text)
  "Whether FRAGMENT is absent from TEXT, which is what `not.toContain' asks."
  (null (search fragment text)))

;;; ---------------------------------------------------------------------------
;;; jsonSchemaToPy
;;; ---------------------------------------------------------------------------

(test maps-the-define-tool-dsl-subset
  (dolist (case (list (cons (list "type" "string") "str")
                      (cons (list "type" "number") "float")
                      (cons (list "type" "boolean") "bool")
                      (cons (list "type" "string" "enum" (vector "a" "b")) "Literal[\"a\", \"b\"]")
                      (cons (list "type" "array" "items" (list "type" "number")) "list[float]")
                      (cons (list "type" "array" "items" (list "type" "string" "enum" (vector "x" "y")))
                            "list[Literal[\"x\", \"y\"]]")
                      (cons (list "type" "array") "list[Any]")
                      (cons (list "type" "object") "dict[str, Any]")
                      (cons (list "type" "object" "properties" +empty-object+) "dict[str, Any]")
                      (cons (list "type" "object" "properties" (list "x" (list "type" "string")))
                            "dict[str, Any]")))
    (is (string= (cdr case) (json-schema-to-py (car case)))
        "~s rendered differently" (car case))))

(test is-total-unsupported-or-hostile-constructs-degrade-to-any-never-throw
  (dolist (schema (list nil 42 "string-schema" +empty-object+
                        (list "oneOf" 7)
                        (list "$ref" "#/defs/x")
                        (list "type" "object" "properties" 7)
                        (list "type" "string" "enum" (vector 1 2))
                        (list "type" "string" "enum" #())))
    (is (stringp (json-schema-to-py schema)) "~s signalled" schema))
  (is (string= "int" (json-schema-to-py (list "type" "integer"))))
  (is (string= "Literal[\"fixed\"]" (json-schema-to-py (list "type" "string" "const" "fixed"))))
  (is (string= "Literal[True]" (json-schema-to-py (list "type" "boolean" "const" t))))
  (is (string= "Literal[1.5]" (json-schema-to-py (list "type" "number" "const" 1.5))))
  (is (string= "Literal[False]" (json-schema-to-py (list "type" "boolean" "enum" (vector :false)))))
  (is (string= "None" (json-schema-to-py (list "type" "null"))))
  (is (string= "str | None" (json-schema-to-py (list "oneOf" (vector (list "type" "string")
                                                                    (list "type" "null"))))))
  (is (string= "Any" (json-schema-to-py (list "oneOf" #()))))
  (is (string= "Any" (json-schema-to-py (list "type" "object" "properties" 7))))
  (is (string= "Any" (json-schema-to-py (list "type" "string" "enum" (vector 1 2)))))
  (is (string= "Any" (json-schema-to-py (list "type" "string" "enum" #())))))

(test leans-on-the-json-writer-to-keep-a-literal-parseable
  ;; Nothing here escapes anything itself: the JSON writer carries both classes of
  ;; code point CPython refuses anywhere in source.  NUL escapes as `\u0000'; a
  ;; lone surrogate as `\ud800', which is ES2019 well-formed stringification and
  ;; what `JSON.stringify' emits (see DSH.UTIL.JSON's writer).
  (is (string= "Literal[\"a\\u0000b\"]"
               (json-schema-to-py (list "type" "string" "const" (format nil "a~cb" (code-char 0))))))
  (is (string= "Literal[\"a\\ud800b\"]"
               (json-schema-to-py (list "type" "string" "enum"
                                        (vector (format nil "a~cb" (code-char #xD800)))))))
  (is (lacks (string (code-char #xD800))
             (json-schema-to-py (list "type" "string" "enum"
                                      (vector (format nil "a~cb" (code-char #xD800)))))))
  ;; And the ones that break this line in particular: a bare quote closing the
  ;; literal early, a trailing odd backslash eating the closing quote, a bare
  ;; newline ending it before its terminator.
  (is (string= "Literal[\"say \\\"hi\\\"\\n\"]"
               (json-schema-to-py (list "type" "string" "const" (format nil "say \"hi\"~%")))))
  (is (string= "Literal[\"ends\\\\\"]"
               (json-schema-to-py (list "type" "string" "const" "ends\\")))))

(test passes-nel-and-the-line-paragraph-separators-through-raw
  (is (string= (format nil "Literal[\"a~cb\"]" (code-char #x2028))
               (json-schema-to-py (list "type" "string" "const" (format nil "a~cb" (code-char #x2028))))))
  (is (string= (format nil "Literal[\"a~cb\"]" (code-char #x2029))
               (json-schema-to-py (list "type" "string" "enum" (vector (format nil "a~cb" (code-char #x2029)))))))
  (is (string= (format nil "Literal[\"a~cb\"]" (code-char #x85))
               (json-schema-to-py (list "type" "string" "const" (format nil "a~cb" (code-char #x85)))))))

(test emits-exact-digits-for-a-beyond-safe-range-integer-literal
  ;; Python integers are arbitrary-precision, so the emitted digits ARE the value
  ;; the model programs against.  A Common Lisp integer is exact too, so the
  ;; digits come straight from it; an integral float is written as the integer it
  ;; holds, which is the original's BigInt path reached through a different door.
  ;; The beyond-safe-range literals are doubles here (`1.0d21'), because the
  ;; Common Lisp reader makes `1e21' a single float.
  (is (string= "Literal[1152921504606846976]"
               (json-schema-to-py (list "type" "integer" "const" 1152921504606846976))))
  (is (string= "Literal[1152921504606846976, -1152921504606846976]"
               (json-schema-to-py (list "type" "integer" "enum"
                                        (vector 1152921504606846976 -1152921504606846976)))))
  (is (string= "Literal[1000000000000000000000]"
               (json-schema-to-py (list "type" "integer" "const" 1.0d21))))
  (is (string= "Literal[1000000000000000000000]"
               (json-schema-to-py (list "type" "number" "const" 1.0d21))))
  (is (string= "Literal[9007199254740991]"
               (json-schema-to-py (list "type" "integer" "const" 9007199254740991))))
  (is (string= "Literal[1.0e-7]"
               (json-schema-to-py (list "type" "number" "const" 1e-7)))))

;;; ---------------------------------------------------------------------------
;;; renderToolsSdkPy
;;; ---------------------------------------------------------------------------

(test declares-identifier-tools-as-async-methods-and-lists-exotic-reserved-names-as-subscript-comments
  (let ((text (render-tools-sdk-py (list (py-exotic) (py-bash) (py-reserved)))))
    (dolist (fragment (list "class Tools(Protocol):"
                            "class BashArgs(TypedDict):"
                            "async def bash(self, args: BashArgs) -> str:"
                            "# tools[\"my-mcp.tool\"](args: dict[str, Any]) -> str"
                            "# tools[\"class\"](args: dict[str, Any]) -> str"
                            "top-level `await`"
                            "exactly two of the names declared below are bound: `tools` and `ToolCallError`"
                            "never `FooArgs(field=1)`, which raises `NameError`"
                            "class ToolCallError(Exception):"
                            "MAY overlap under `asyncio.gather`"
                            "lossless JSON"
                            "```python"
                            "tools: Tools"))
      (is (has fragment text) "missing ~s" fragment))))

(test py-names-both-required-call-arguments-not-just-the-program
  (let ((text (render-tools-sdk-py
               (list (tool "bash" "Run a shell command."
                           (parameter-schema-spec-to-json-schema
                            (list "command" (list "type" "string" "required" t)
                                  "description" (list "type" "string" "required" t)))
                           (list "type" "string"))))))
    (is (has "`code`" text))
    (is (has "`description`" text))
    (is (has "two required arguments" text))))

(test renders-required-as-plain-fields-and-optional-as-notrequired-with-per-field-comments
  (let ((text (render-tools-sdk-py
               (list (tool "search" "Search for text."
                           (parameter-schema-spec-to-json-schema
                            (list "query" (list "type" "string" "required" t
                                                "description" "What to search for.")
                                  "limit" (list "type" "number" "description" "Max results.")))
                           (list "type" "string"))))))
    (is (has "class SearchArgs(TypedDict):" text))
    (is (has "    # What to search for." text))
    (is (has "    query: str" text))
    (is (has "    # Max results." text))
    (is (has "    limit: NotRequired[float]" text))
    (is (has "async def search(self, args: SearchArgs) -> str:" text))
    ;; The import line lists exactly what the render used: NotRequired because an
    ;; optional field used it, and no Any because every type is concrete.
    (is (has "from typing import NotRequired, Protocol, TypedDict" text))))

(test prefixes-tool-when-a-name-camelcases-to-a-non-letter-head-and-degrades-a-malformed-schema
  (let ((text (render-tools-sdk-py
               (list (tool "1st-tool" "Hostile-shape probe."
                           (list "type" "object" "properties" (list "field" (list "type" "string"
                                                                                  "description" 42)))
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "ok" (list "type" "boolean"))
                                 "required" (vector "ok")))))))
    (is (has "# tools[\"1st-tool\"](args: Any) -> Tool1stToolOutput" text))
    (is (has "class Tool1stToolOutput(TypedDict):" text))
    (is (has "    ok: bool" text))))

(test treats-every-field-as-optional-when-the-object-carries-no-required-array
  (let ((text (render-tools-sdk-py
               (list (tool "all_optional" "No required array."
                           (list "type" "object" "properties" (list "flag" (list "type" "boolean")))
                           (list "type" "string"))))))
    (is (has "    flag: NotRequired[bool]" text))))

(test renders-an-enum-inside-an-object-property-as-a-literal-field
  (let ((text (render-tools-sdk-py
               (list (tool "mode_tool" "Pick a mode."
                           (parameter-schema-spec-to-json-schema
                            (list "mode" (list "type" "string" "required" t
                                               "enum" (vector "fast" "slow"))))
                           (list "type" "string"))))))
    (is (has "class ModeToolArgs(TypedDict):" text))
    (is (has "    mode: Literal[\"fast\", \"slow\"]" text))
    (is (has "from typing import Literal, Protocol, TypedDict" text))))

(test renders-one-level-of-nested-object-as-its-own-named-typeddict-declared-before-the-parent
  (let ((text (render-tools-sdk-py
               (list (tool "workflow" "Run a workflow."
                           (parameter-schema-spec-to-json-schema
                            (list "meta" (list "type" "object" "required" t
                                               "additionalProperties" :false
                                               "description" "Identity block."
                                               "properties" (list "name" (list "type" "string"
                                                                               "required" t
                                                                               "description" "Short name.")
                                                                  "phases" (list "type" "array"
                                                                                 "items" (list "type" "object"
                                                                                               "additionalProperties" :false
                                                                                               "properties" (list "title" (list "type" "string"
                                                                                                                                "required" t
                                                                                                                                "description" "Phase title."))))))))
                           (list "type" "string"))))))
    (is (has "class WorkflowArgsMeta(TypedDict):" text))
    (is (has "class WorkflowArgsMetaPhases(TypedDict):" text))
    (is (has "    meta: WorkflowArgsMeta" text))
    (is (has "    phases: NotRequired[list[WorkflowArgsMetaPhases]]" text))
    (is (< (index-of "class WorkflowArgsMetaPhases" text) (index-of "class WorkflowArgsMeta(TypedDict):" text)))
    (is (< (index-of "class WorkflowArgsMeta(TypedDict):" text) (index-of "class WorkflowArgs(TypedDict):" text)))
    (is (< (index-of "class WorkflowArgs(TypedDict):" text) (index-of "class Tools(Protocol):" text)))))

(test renders-a-oneof-of-object-branches-as-a-union-of-named-typeddicts
  (let ((text (render-tools-sdk-py
               (list (tool "act" "Union output."
                           (list "type" "object" "additionalProperties" :false "properties" +empty-object+)
                           (list "oneOf" (vector (list "type" "object" "additionalProperties" :false
                                                       "properties" (list "ok" (list "type" "boolean"))
                                                       "required" (vector "ok"))
                                                 (list "type" "object" "additionalProperties" :false
                                                       "properties" (list "err" (list "type" "string"))
                                                       "required" (vector "err")))))))))
    (is (has "class ActOutput1(TypedDict):" text))
    (is (has "class ActOutput2(TypedDict):" text))
    (is (has "-> ActOutput1 | ActOutput2" text))
    (is (< (index-of "class ActOutput1(TypedDict):" text) (index-of "class Tools(Protocol):" text)))))

(test degrades-a-context-free-oneof-of-object-branches-to-a-union-of-dicts
  (let ((object (list "type" "object" "additionalProperties" :false
                      "properties" (list "ok" (list "type" "boolean")) "required" (vector "ok"))))
    (is (string= "dict[str, Any] | str"
                 (json-schema-to-py (list "oneOf" (vector object (list "type" "string"))))))
    (is (string= "dict[str, Any] | dict[str, Any]" (json-schema-to-py (list "oneOf" (vector object object)))))
    (is (string= "list[dict[str, Any] | str]"
                 (json-schema-to-py (list "type" "array"
                                          "items" (list "oneOf" (vector object (list "type" "string")))))))))

(test suffixes-a-counter-when-two-tools-camelcase-to-the-same-class-base
  (let ((text (render-tools-sdk-py
               (list (tool "my-tool" "Dash form."
                           (parameter-schema-spec-to-json-schema (list "x" (list "type" "string" "required" t)))
                           (list "type" "string"))
                     (tool "my.tool" "Dot form."
                           (parameter-schema-spec-to-json-schema (list "y" (list "type" "string" "required" t)))
                           (list "type" "string"))))))
    (is (has "class MyToolArgs(TypedDict):" text))
    (is (has "class MyToolArgs2(TypedDict):" text))))

(test caps-class-name-length-so-a-deep-single-field-chain-stays-linear
  (let ((schema (list "type" "string")))
    (dotimes (index 4000)
      (setf schema (list "type" "object" "additionalProperties" :false
                         "properties" (list "inner" schema) "required" (vector "inner"))))
    (let* ((text (render-tools-sdk-py (list (tool "deep" "Deep chain." schema (list "type" "string")))))
           (longest (loop for start = 0 then (+ position 6)
                          for position = (search "class " text :start2 start)
                          while position
                          maximize (let ((end (position #\( text :start (+ position 6))))
                                     (- end (+ position 6))))))
      (is (<= longest 140))
      (is (< (length text) (* 4000 400))))))

(test skips-an-already-taken-counter-suffix-when-a-sibling-object-occupies-it
  (flet ((obj (field) (list "type" "object" "additionalProperties" :false
                            "properties" (list field (list "type" "string")))))
    (let ((text (render-tools-sdk-py
                 (list (tool "foo" "Sibling objects with colliding class bases."
                             (list "type" "object" "additionalProperties" :false
                                   "properties" (list "phase" (obj "a") "phase2" (obj "b") "Phase" (obj "c"))
                                   "required" (vector "phase" "phase2" "Phase"))
                             (list "type" "string"))))))
      (is (has "class FooArgsPhase(TypedDict):" text))
      (is (has "class FooArgsPhase2(TypedDict):" text))
      (is (has "class FooArgsPhase3(TypedDict):" text)))))

(test references-the-named-typeddict-from-a-reserved-subscript-tool
  (let ((text (render-tools-sdk-py
               (list (tool "class" "Reserved word tool."
                           (parameter-schema-spec-to-json-schema
                            (list "value" (list "type" "string" "required" t)))
                           (list "type" "string"))))))
    (is (has "class ClassArgs(TypedDict):" text))
    (is (has "# tools[\"class\"](args: ClassArgs) -> str" text))))

(test degrades-an-object-to-dict-when-a-field-name-is-not-a-legal-python-attribute
  (let ((text (render-tools-sdk-py
               (list (tool "weird_fields" "Has an illegal field name."
                           (list "type" "object" "properties" (list "a-b" (list "type" "string")))
                           (list "type" "string"))))))
    (is (has "async def weird_fields(self, args: dict[str, Any]) -> str:" text))
    (is (lacks "WeirdFieldsArgs" text))))

(test keeps-soft-keyword-field-names-as-typeddict-fields
  (let ((text (render-tools-sdk-py
               (list (tool "search" "Soft keywords as fields."
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "match" (list "type" "string")
                                                    "case" (list "type" "boolean")
                                                    "type" (list "type" "string"))
                                 "required" (vector "match"))
                           (list "type" "string"))))))
    (is (has "class SearchArgs(TypedDict):" text))
    (is (has "match: str" text))
    (is (has "case: NotRequired[bool]" text))
    (is (has "type: NotRequired[str]" text))
    (is (lacks "dict[str, Any]" text))))

(test keeps-a-non-ascii-field-name-as-a-typeddict-field-and-derives-its-class-name
  (let ((text (render-tools-sdk-py
               (list (tool "搜索" "Unicode identifiers."
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "路径" (list "type" "string")
                                                    "opts" (list "type" "object" "additionalProperties" :false
                                                                 "properties" (list "深度" (list "type" "number"))))
                                 "required" (vector "路径"))
                           (list "type" "string"))))))
    (is (has "async def 搜索(self, args: 搜索Args) -> str:" text))
    (is (has "class 搜索Args(TypedDict):" text))
    (is (has "    路径: str" text))
    (is (has "class 搜索ArgsOpts(TypedDict):" text))
    (is (has "    深度: NotRequired[float]" text))
    (is (lacks "dict[str, Any]" text))))

(test degrades-a-field-name-that-nfkc-normalizes-to-something-else
  (let ((text (render-tools-sdk-py
               (list (tool "ligature" "Normalizing field name."
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list (concatenate 'string (string (code-char #xFB01)) "eld")
                                                    (list "type" "string")))
                           (list "type" "string"))))))
    (is (has "async def ligature(self, args: dict[str, Any]) -> str:" text))
    (is (lacks "ﬁeld:" text))
    (is (lacks "field:" text))))

(test keeps-u+200c-in-a-name-tail-while-rejecting-it-at-a-name-head
  (flet ((of (name)
           (tool name (format nil "Tool ~a." name)
                 (list "type" "object" "additionalProperties" :false
                       "properties" (list (format nil "a~cb" (code-char #x200C)) (list "type" "string")))
                 (list "type" "string"))))
    (let ((text (render-tools-sdk-py (list (of "ping") (of (format nil "~cb" (code-char #x200C)))))))
      (is (has "async def ping(self, args: PingArgs) -> str:" text))
      (is (has (format nil "    a~cb: NotRequired[str]" (code-char #x200C)) text))
      (is (has (format nil "# tools[\"~cb\"](args: Tool~cbArgs) -> str" (code-char #x200C) (code-char #x200C))
               text))
      (is (has (format nil "class Tool~cbArgs(TypedDict):" (code-char #x200C)) text))
      (is (lacks (format nil "async def ~cb" (code-char #x200C)) text)))))

(test subscripts-a-tool-name-that-nfkc-normalizes-while-declaring-a-plain-unicode-one
  ;; The ligature name cannot be a method, because `async def ﬁnd' would define
  ;; `find'; its TypedDict is still named and referenced.  The class name is the
  ;; port's own spelling: the original's multi-character uppercase mapping
  ;; (`ﬁ'.toUpperCase()' is `FI') has no counterpart in CHAR-UPCASE, so the fold
  ;; to `find' comes from the normalization step instead.
  (flet ((of (name)
           (tool name (format nil "Tool ~a." name)
                 (list "type" "object" "additionalProperties" :false
                       "properties" (list "q" (list "type" "string")) "required" (vector "q"))
                 (list "type" "string"))))
    (let ((text (render-tools-sdk-py (list (of "路径") (of (concatenate 'string (string (code-char #xFB01)) "nd"))))))
      (is (has "async def 路径(self, args: 路径Args) -> str:" text))
      (is (has "# tools[\"ﬁnd\"](args: findArgs) -> str" text))
      (is (has "class findArgs(TypedDict):" text))
      (is (lacks "async def ﬁnd" text))
      (is (lacks "async def find" text)))))

;; The original's `derives a class name through the case-mapping table' has no
;; counterpart here: it pins that the head capitalization reads a table the
;; bare-name predicate never consults, and the two engines' tables disagree on
;; its code point (SBCL maps U+019B to itself; Node maps it to U+A7DC).  The case
;; is dropped rather than rewritten, per the batch's decision.

(test caps-an-astral-class-name-by-characters
  ;; The original's case drops a half-cut surrogate pair, because its `slice'
  ;; counts UTF-16 code units.  A Common Lisp string is a sequence of code
  ;; points, so the cap counts characters and there is no pair to cut: the same
  ;; name caps at 120 characters here rather than at 60.
  (let* ((ahsa (string (code-char #x10330)))
         (text (render-tools-sdk-py
                (list (tool (apply #'concatenate 'string (make-list 200 :initial-element ahsa))
                            "Astral name."
                            (list "type" "object" "additionalProperties" :false
                                  "properties" (list "a" (list "type" "string")))
                            (list "type" "string")))))
         ;; The declaration for the AHSA-named class, not the `ToolCallError'
         ;; class that precedes it.
         (start (+ 6 (search (concatenate 'string "class " ahsa) text)))
         (name (subseq text start (position #\( text :start start))))
    (is (string= (apply #'concatenate 'string (make-list 120 :initial-element ahsa)) name))))

(test normalizes-the-seam-the-tool-prefix-creates
  ;; U+0301 is XID_Continue but not XID_Start, so the name takes the `Tool'
  ;; prefix — and `Tool' ends in a letter the mark composes with.  Normalizing
  ;; only the prefixed part would emit a name CPython compiles differently.
  (let ((text (render-tools-sdk-py
               (list (tool (format nil "~cabc" (code-char #x0301)) "Combining-mark head."
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "q" (list "type" "string")) "required" (vector "q"))
                           (list "type" "string"))))))
    (is (has (format nil "class Too~cabcArgs(TypedDict):" (code-char #x013A)) text))
    (is (has (format nil "# tools[\"~cabc\"](args: Too~cabcArgs) -> str"
                     (code-char #x0301) (code-char #x013A))
             text))
    (is (lacks (format nil "Tool~c" (code-char #x0301)) text))))

(test normalizes-a-class-name-join-where-two-separately-stable-segments-compose
  (let* ((ga (string (code-char #xAC00)))
         (l (string (code-char #x1100)))
         (v (string (code-char #x1161)))
         (text (render-tools-sdk-py
                (list (tool "x" "Jamo field names."
                            (list "type" "object" "additionalProperties" :false
                                  "required" (vector (concatenate 'string ga l))
                                  "properties" (list (concatenate 'string ga l)
                                                     (list "type" "object" "additionalProperties" :false
                                                           "required" (vector (concatenate 'string v "x"))
                                                           "properties" (list (concatenate 'string v "x")
                                                                              (list "type" "object"
                                                                                    "additionalProperties" :false
                                                                                    "properties" (list "q" (list "type" "string")))))))
                            (list "type" "string"))))))
    (is (has (format nil "class XArgs~c~cx(TypedDict):" (code-char #xAC00) (code-char #xAC00)) text))
    (is (has (format nil "    ~cx: XArgs~c~cx" (code-char #x1161) (code-char #xAC00) (code-char #xAC00)) text))
    (is (lacks (format nil "~c~c" (code-char #x1100) (code-char #x1161)) text))
    (is (has (format nil "class XArgs~c~c(TypedDict):" (code-char #xAC00) (code-char #x1100)) text))))

(test routes-a-fold-collision-through-the-counter-that-raw-byte-dedup-would-miss
  (let* ((ga (string (code-char #xAC00)))
         (l (string (code-char #x1100)))
         (v (string (code-char #x1161)))
         (text (render-tools-sdk-py
                (list (tool "x" "Colliding jamo joins."
                            (list "type" "object" "additionalProperties" :false
                                  "required" (vector ga l)
                                  "properties" (list ga (list "type" "object" "additionalProperties" :false
                                                              "required" (vector "q")
                                                              "properties" (list "q" (list "type" "string")))
                                                     l (list "type" "object" "additionalProperties" :false
                                                             "required" (vector v)
                                                             "properties" (list v (list "type" "object"
                                                                                        "additionalProperties" :false
                                                                                        "required" (vector "q")
                                                                                        "properties" (list "q" (list "type" "string")))))))
                            (list "type" "string"))))))
    (is (has (format nil "class XArgs~c(TypedDict):" (code-char #xAC00)) text))
    (is (has (format nil "class XArgs~c2(TypedDict):" (code-char #xAC00)) text))
    (is (has (format nil "    ~c: XArgs~c2" (code-char #x1161) (code-char #xAC00)) text))))

(test names-both-branches-of-a-oneof-of-objects-on-the-argument-side
  (let ((text (render-tools-sdk-py
               (list (tool "x" "Union arguments."
                           (list "oneOf" (vector (list "type" "object" "additionalProperties" :false
                                                       "required" (vector "a")
                                                       "properties" (list "a" (list "type" "string")))
                                                 (list "type" "object" "additionalProperties" :false
                                                       "required" (vector "b")
                                                       "properties" (list "b" (list "type" "number")))))
                           (list "type" "string"))))))
    (is (has "class XArgs1(TypedDict):" text))
    (is (has "class XArgs2(TypedDict):" text))
    (is (has "async def x(self, args: XArgs1 | XArgs2) -> str:" text))))

(test declares-a-closed-empty-object-with-omitted-properties-as-an-empty-typeddict
  (let ((text (render-tools-sdk-py
               (list (tool "closed" "Closed empty object with omitted properties."
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "inner" (list "type" "object" "additionalProperties" :false))
                                 "required" (vector "inner"))
                           (list "type" "string"))))))
    (is (has (format nil "class ClosedArgsInner(TypedDict):~%    pass") text))
    (is (has "inner: ClosedArgsInner" text))
    (is (lacks "dict[str, Any]" text))))

(test degrades-an-open-object-with-omitted-properties-to-dict
  (is (string= "dict[str, Any]" (json-schema-to-py (list "type" "object" "properties" +empty-object+))))
  (is (string= "dict[str, Any]" (json-schema-to-py (list "type" "object")))))

(test renders-docstrings-for-descriptions-and-orders-emissions-lexicographically
  (let ((text (render-tools-sdk-py (list (py-bash) (py-exotic)))))
    (is (has "\"\"\"Run a shell command.\"\"\"" text))
    (is (has "# tools[\"my-mcp.tool\"]" text))
    (is (has "#   Exotic name." text))
    (is (< (index-of "async def bash" text) (index-of "# tools[\"my-mcp.tool\"]" text)))))

(test places-a-docstring-as-the-first-statement-of-its-own-method-body
  (let* ((second (tool "zzz" "Second by name."
                       (parameter-schema-spec-to-json-schema +empty-object+)
                       (list "type" "string")))
         (lines (loop with text = (render-tools-sdk-py (list (py-bash) second))
                      with start = 0
                      for position = (position #\Newline text :start start)
                      collect (subseq text start (or position (length text)))
                      while position
                      do (setf start (1+ position)))))
    (dolist (case (list (cons "bash" "Run a shell command.") (cons "zzz" "Second by name.")))
      (let* ((signature (format nil "    async def ~a(" (car case)))
             (index (position-if (lambda (line) (eql 0 (search signature line))) lines)))
        (is (not (null index)) "no signature for ~a" (car case))
        ;; The line ends in `:', not the `: ...' stub — a docstring IS the whole
        ;; body.
        (is (eql #\: (char (nth index lines) (1- (length (nth index lines)))))
            "the signature line ends in a colon rather than the stub")
        (is (string= (format nil "        \"\"\"~a\"\"\"" (cdr case)) (nth (1+ index) lines)))))
    (is (null (remove-if-not (lambda (line) (eql 0 (search "    \"\"\"" line))) lines)))))

(test orders-subscript-entries-against-methods-by-name
  (let* ((no-args (parameter-schema-spec-to-json-schema +empty-object+))
         (text (render-tools-sdk-py (list (tool "z" "Last by name." no-args (list "type" "string"))
                                          (tool "a-tool" "First by name." no-args (list "type" "string"))))))
    (is (< (index-of "# tools[\"a-tool\"]" text) (index-of "async def z" text)))
    (is (lacks (format nil "    pass") text))))

(test is-deterministic-byte-identical-output-regardless-of-input-order-or-duplication
  (is (string= (render-tools-sdk-py (list (py-bash) (py-exotic)))
               (render-tools-sdk-py (list (py-exotic) (py-bash)))))
  (is (string= (render-tools-sdk-py (list (py-bash) (py-bash)))
               (render-tools-sdk-py (list (py-bash) (py-bash))))))

(test renders-a-pass-body-and-a-minimal-import-for-an-empty-tool-set
  (let ((text (render-tools-sdk-py '())))
    (is (has "class Tools(Protocol):" text))
    (is (has "    pass" text))
    (is (has "from typing import Protocol" text))))

(test omits-the-docstring-and-comment-when-a-schema-has-no-description
  (let* ((undescribed-identifier (tool "plain" "" (parameter-schema-spec-to-json-schema +empty-object+)
                                       (list "type" "string")))
         (undescribed-exotic (tool "weird-name" "" (parameter-schema-spec-to-json-schema +empty-object+)
                                   (list "type" "string")))
         (text (render-tools-sdk-py (list undescribed-identifier undescribed-exotic))))
    (is (has "async def plain(self, args: dict[str, Any]) -> str: ..." text))
    (is (lacks "\"\"\"" text))
    (is (has "# tools[\"weird-name\"]" text))
    (is (null (remove-if-not (lambda (line) (eql 0 (search "    #   " line)))
                             (loop with start = 0
                                   for position = (position #\Newline text :start start)
                                   collect (subseq text start (or position (length text)))
                                   while position
                                   do (setf start (1+ position))))))
    ;; A whitespace-only description collapses to nothing and is treated as
    ;; absent, so the rendering is byte-identical to the undescribed one.
    (is (string= text (render-tools-sdk-py (list (tool "plain" (format nil " ~c~%~c " #\Tab #\Space)
                                                        (parameter-schema-spec-to-json-schema +empty-object+)
                                                        (list "type" "string"))
                                                 (tool "weird-name" "   "
                                                       (parameter-schema-spec-to-json-schema +empty-object+)
                                                       (list "type" "string"))))))))

(test marks-an-open-object-typeddict-and-declares-a-closed-empty-object
  (let ((text (render-tools-sdk-py
               (list (tool "openness" ""
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "open" (list "type" "object" "additionalProperties" t
                                                                 "properties" (list "x" (list "type" "string"))
                                                                 "required" (vector "x"))
                                                    "closedEmpty" (list "type" "object"
                                                                        "additionalProperties" :false
                                                                        "properties" +empty-object+))
                                 "required" (vector "open" "closedEmpty"))
                           (list "type" "string"))))))
    (is (has "class OpennessArgsOpen(TypedDict):" text))
    (is (has (format nil "class OpennessArgsOpen(TypedDict):~%    x: str~%    # Additional keys beyond those declared are allowed.")
             text))
    (is (has "closedEmpty: OpennessArgsClosedEmpty" text))
    (is (has (format nil "class OpennessArgsClosedEmpty(TypedDict):~%    pass") text))))

(test renders-a-deeply-nested-array-schema-capped-at-the-bracket-limit
  (let ((deep (list "type" "string")))
    (dotimes (index 20000)
      (setf deep (list "type" "array" "items" deep)))
    (let ((type (json-schema-to-py deep)))
      (is (eql 0 (search "list[list[" type)))
      (is (string= (format nil "~{~a~}Any~{~a~}"
                           (make-list 180 :initial-element "list[") (make-list 180 :initial-element "]"))
                   type)))))

(test keeps-a-chain-just-under-the-nesting-cap-exact-and-restarts-nesting-per-field
  (let ((under (list "type" "string")))
    (dotimes (index 179)
      (setf under (list "type" "array" "items" under)))
    (let ((expected (format nil "~{~a~}str~{~a~}"
                            (make-list 179 :initial-element "list[") (make-list 179 :initial-element "]"))))
      (is (string= expected (json-schema-to-py under)))
      (let ((text (render-tools-sdk-py
                   (list (tool "deep_field" "Deep array under a field."
                               (list "type" "object" "additionalProperties" :false
                                     "properties" (list "rows" under) "required" (vector "rows"))
                               (list "type" "string"))))))
        (is (has (format nil "    rows: ~a" expected) text))))))

(test caps-the-argument-annotation-the-site-whose-enclosing-paren-stays-open
  (flet ((rooted (depth)
           (let ((schema (list "type" "string" "const" "x")))
             (dotimes (index depth)
               (setf schema (list "type" "array" "items" schema)))
             (tool "rooted" "Array-rooted parameters." schema (list "type" "string")))))
    (let ((worst (render-tools-sdk-py (list (rooted 180)))))
      (is (has (format nil "async def rooted(self, args: ~{~a~}Literal[\"x\"]~{~a~}) -> str:"
                       (make-list 180 :initial-element "list[") (make-list 180 :initial-element "]"))
               worst)))
    (is (has (format nil "async def rooted(self, args: ~{~a~}Any~{~a~}) -> str:"
                     (make-list 180 :initial-element "list[") (make-list 180 :initial-element "]"))
             (render-tools-sdk-py (list (rooted 181)))))
    ;; The argument annotation is the worst emission site: 181 brackets on it
    ;; plus the still-open parameter-list paren is the 182 the cap is chosen
    ;; against, and CPython's tokenizer limit is 200.
    (let* ((text (render-tools-sdk-py (list (rooted 180))))
           (annotation (subseq text (+ (index-of "async def rooted(self, args: " text)
                                       (length "async def rooted(self, args: "))
                                (index-of ") -> str:" text))))
      (is (= 181 (text-occurrences "[" annotation))))
    ;; An object ancestor takes the chain out of that site: a field annotation is
    ;; its own logical line, so the same chain lands one level shallower.
    (is (has (format nil "    rows: ~{~a~}Any~{~a~}"
                     (make-list 179 :initial-element "list[") (make-list 179 :initial-element "]"))
             (render-tools-sdk-py
              (list (tool "boxed" "Boxed." (list "type" "object" "additionalProperties" :false
                                                 "properties" (list "rows" (field (rooted 180) "parameters"))
                                                 "required" (vector "rows"))
                          (list "type" "string"))))))))

(test renders-a-deeply-nested-oneof-chain-in-linear-time
  (let ((deep (list "type" "string")))
    (dotimes (index 100000)
      (setf deep (list "oneOf" (vector deep (list "type" "null")))))
    (let ((type (json-schema-to-py deep)))
      (is (eql 0 (search "str | None" type)))
      (is (string= " | None" type :start2 (- (length type) 7)))
      (is (= (length type) (+ 3 (* 7 100000)))))))

(test names-a-deep-oneof-of-object-chain-in-linear-time
  (let ((deep (list "type" "object" "additionalProperties" :false "properties" +empty-object+)))
    (dotimes (index 60000)
      (setf deep (list "oneOf" (vector deep (list "type" "object" "additionalProperties" :false
                                                  "properties" +empty-object+)))))
    (let* ((text (render-tools-sdk-py
                  (list (tool "deep" "Deep oneOf-object chain."
                              (list "type" "object" "additionalProperties" :false
                                    "properties" (list "root" deep) "required" (vector "root"))
                              (list "type" "string")))))
           (longest (loop for start = 0 then (+ position 6)
                          for position = (search "class " text :start2 start)
                          while position
                          maximize (let ((end (position #\( text :start (+ position 6))))
                                     (- end (+ position 6))))))
      (is (<= longest 140))
      (is (has "class Tools(Protocol):" text)))))

(test caps-the-class-name-for-a-tool-whose-name-exceeds-the-base-length-limit
  (let* ((long-name (format nil "x_~a" (make-string 200 :initial-element #\a)))
         (text (render-tools-sdk-py
                (list (tool long-name "Long name."
                            (list "type" "object" "additionalProperties" :false
                                  "properties" (list "f" (list "type" "string")) "required" (vector "f"))
                            (list "type" "string")))))
         (longest (loop for start = 0 then (+ position 6)
                        for position = (search "class " text :start2 start)
                        while position
                        maximize (let ((end (position #\( text :start (+ position 6))))
                                   (- end (+ position 6))))))
    (is (<= longest 140))
    (is (has "class Tools(Protocol):" text))))

(test emits-pass-for-a-subscript-only-tool-set
  (let ((text (render-tools-sdk-py
               (list (tool "my-exotic.tool" "" (parameter-schema-spec-to-json-schema +empty-object+)
                           (list "type" "string"))))))
    (is (has (format nil "class Tools(Protocol):~%    pass~%    # tools[\"my-exotic.tool\"]") text))))

(test degrades-an-object-whose-field-would-be-name-mangled
  (let ((text (render-tools-sdk-py
               (list (tool "mangler" ""
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "__token" (list "type" "string"))
                                 "required" (vector "__token"))
                           (list "type" "string"))))))
    (is (has "async def mangler(self, args: dict[str, Any]) -> str: ..." text))
    (is (lacks "__token:" text))
    ;; A dunder-form field is not mangled and stays expressible.
    (is (has "__meta__: str"
             (render-tools-sdk-py
              (list (tool "dunder" ""
                          (list "type" "object" "additionalProperties" :false
                                "properties" (list "__meta__" (list "type" "string"))
                                "required" (vector "__meta__"))
                          (list "type" "string"))))))))

(test degrades-an-object-with-a-__debug__-field
  (let ((text (render-tools-sdk-py
               (list (tool "debugger" ""
                           (list "type" "object" "additionalProperties" :false
                                 "properties" (list "__debug__" (list "type" "string"))
                                 "required" (vector "__debug__"))
                           (list "type" "string"))))))
    (is (has "async def debugger(self, args: dict[str, Any]) -> str: ..." text))
    (is (lacks "__debug__" text))))

(test routes-every-underscore-leading-tool-name-to-subscript-access
  (let ((text (render-tools-sdk-py
               (mapcar (lambda (name) (tool name "Leading underscore."
                                            (parameter-schema-spec-to-json-schema +empty-object+)
                                            (list "type" "string")))
                       '("_foo" "__meta__" "__token")))))
    (dolist (name '("_foo" "__meta__" "__token"))
      (is (has (format nil "# tools[~a](args: dict[str, Any]) -> str" (json-stringify name)) text))
      (is (lacks (format nil "async def ~a(" name) text)))
    (is (has "    pass" text))))

(test quotes-a-tool-name-through-the-same-writer-the-literal-path-depends-on
  ;; A lone surrogate is reachable in a name, and this path has no fallback
  ;; behind it, only the writer's well-formed stringification — so the raw code
  ;; point never reaches the emitted text, which would make the block
  ;; uncompilable, exactly as on the `Literal[...]' path.
  (let ((text (render-tools-sdk-py
               (list (tool (format nil "a~cb" (code-char #xD800)) "Lone surrogate in the name."
                           (parameter-schema-spec-to-json-schema +empty-object+)
                           (list "type" "string"))))))
    (is (has "# tools[\"a\\ud800b\"](args: dict[str, Any]) -> str" text))
    (is (lacks (string (code-char #xD800)) text))))

(test escapes-quotes-and-backslashes-in-descriptions
  (is (has "\"\"\"ends in a quote\\\"\"\"\"" (render-tools-sdk-py (list (described-tool "ends in a quote\"")))))
  (is (has "\"\"\"ends in a backslash\\\\\"\"\""
           (render-tools-sdk-py (list (described-tool "ends in a backslash\\")))))
  (is (has "\"\"\"contains \\\"\\\"\\\" triple quote\"\"\""
           (render-tools-sdk-py (list (described-tool "contains \"\"\" triple quote"))))))

(test escapes-unprintable-control-characters
  (let ((nul (render-tools-sdk-py (list (described-tool (format nil "before~cafter" (code-char 0)))))))
    (is (lacks (string (code-char 0)) nul))
    (is (has "\"\"\"before\\\\x00after\"\"\"" nul))
    (is (has "# before\\x00after" nul)))
  (is (has "bell\\x07esc\\x1bdel\\x7f"
           (render-tools-sdk-py
            (list (described-tool (format nil "bell~cesc~cdel~c" (code-char 7) (code-char #x1B) #\Del))))))
  (is (has "\"\"\"tab newline cr\"\"\""
           (render-tools-sdk-py (list (described-tool (format nil "tab~cnewline~ccr~c" #\Tab #\Newline #\Return))))))
  (let ((nel (render-tools-sdk-py (list (described-tool (format nil "a~cb" (code-char #x85)))))))
    (is (lacks (string (code-char #x85)) nel))
    (is (has "# a\\x85b" nel)))
  (is (has "csi\\x9bst\\x9cend\\x9f"
           (render-tools-sdk-py
            (list (described-tool (format nil "csi~cst~cend~c"
                                          (code-char #x9B) (code-char #x9C) (code-char #x9F)))))))
  (is (has "\"\"\"nb sp\"\"\""
           (render-tools-sdk-py (list (described-tool (format nil "nb~csp" (code-char #xA0)))))))
  ;; A `Cf' formatting character passes through: it terminates neither a string
  ;; literal nor a comment.
  (is (has (format nil "\"\"\"zero~cwidth\"\"\"" (code-char #x200B))
           (render-tools-sdk-py (list (described-tool (format nil "zero~cwidth" (code-char #x200B)))))))
  (is (has "# \\x85"
           (render-tools-sdk-py (list (described-tool (format nil " ~c " (code-char #x85))))))))

(test escapes-unpaired-surrogates
  (let ((high (render-tools-sdk-py (list (described-tool (format nil "a~cb" (code-char #xD800)))))))
    (is (lacks (string (code-char #xD800)) high))
    (is (has "# a\\ud800b" high))
    (is (has "\"\"\"a\\\\ud800b\"\"\"" high)))
  (is (has "# a\\udfffb"
           (render-tools-sdk-py (list (described-tool (format nil "a~cb" (code-char #xDFFF)))))))
  ;; A well-formed pair is one astral code point, so an emoji survives intact.
  (is (has (format nil "\"\"\"emoji ~c ok\"\"\"" (code-char #x1F600))
           (render-tools-sdk-py
            (list (described-tool (format nil "emoji ~c ok" (code-char #x1F600))))))))