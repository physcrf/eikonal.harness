;;;; ts-types.lisp --- the TypeScript SDK text the model programs against
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/ts-types.ts).  One projection of the
;;;; registered tool schemas: JSON-SCHEMA.LISP and this file are two views of the
;;;; same store, the first enforcing a schema and this one rendering the
;;;; `declare const tools' API that a PTC mode program is written against.
;;;;
;;;; Dropped, with the reason.
;;;;
;;;;   The composable type document
;;;;     The original renders into a tree of `TypeDocument' parts and flattens it
;;;;     with an explicit work stack, so that a deep schema costs one string
;;;;     materialization rather than one per level.  Common Lisp strings are not
;;;;     ropes, and the cost the tree avoids is JavaScript's; a recursive render
;;;;     building one string per node is what this port does instead.  The one
;;;;     thing the tree carries that a string does not is
;;;;     `containsUnionOrIntersection', which decides whether an array item type
;;;;     needs parentheses (`("a" | "b")[]'); testing the rendered child text for
;;;;     `|' or `&' answers the same question, because the flag is only ever set
;;;;     by such a character appearing in some part at some depth.
;;;;
;;;;   The explicit render frames
;;;;     `SchemaRenderFrame' exists for stack safety, the same trade JSON-SCHEMA
;;;;     and SCHEMA decline; the walk here recurses.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +ts-sdk-json-value+ "type JsonValue = null | boolean | number | string | JsonValue[] | { [key: string]: JsonValue }"
  :test #'equalp
  :documentation "The JsonValue declaration the SDK block opens with, pinned as model-facing text.")

(defun ts-sdk-instructions (program-format)
  "The usage contract rendered above the declarations for PROGRAM-FORMAT.

`:FUNCTION-BODY' describes the erasable TypeScript function body.  `:REPL' and
`:SCRIPT' describe a program to execute instead, because neither has a `return'
position and announcing one would make the model emit text the runtime discards."
  (format nil "## Writing code for run_code~%~%~
`run_code` takes two required arguments: `code`, ~a, and `description`, a short summary of what the program does. The declarations below are SDK bindings for this program. A declaration does not make its name a directly callable tool; only names supplied as separate tool schemas may be called directly."
          (if (eq program-format :function-body)
              "the body of an async TypeScript function (erasable syntax only — no `enum` or namespaces; type annotations are advisory, the code runs type-stripped)"
              "the program to execute")))

(defun ts-sdk-program-instructions (program-format)
  "The program-side contract for PROGRAM-FORMAT, pinned byte for byte."
  (format nil "Inside the program:~%~%~
- Call tools as `await tools.name(args)` — quoted access for exotic names: `tools[\"my-tool\"](args)`. Every call resolves to the tool's typed canonical JSON value. Tool arguments must be lossless JSON.~%~
- A FAILED tool call rejects with `ToolCallError`, whose `toolName` identifies the failed tool and whose `message` is human-readable — `try/catch` it to handle and continue.~%~
- Independent read-only calls MAY overlap under `Promise.all` (safe calls run concurrently; mutating calls run alone, in submission order). Sequence dependent work with `await`.~%~
- ~a A successful tool result containing an image is attached after the run so you can inspect it on the next step; every other intermediate result stays out of the conversation, so extract just what you need.~%~%~
Program-only SDK bindings:"
          (if (eq program-format :function-body)
              "Emit results with `return` and/or `console.log(...)`. Only what you print or return is program output."
              "Only values emitted as program output enter the conversation.")))

;;; ---------------------------------------------------------------------------
;;; Text helpers
;;; ---------------------------------------------------------------------------

(defun %ts-identifier-p (name)
  "Whether NAME is a valid bare TypeScript identifier, so a key needs no quotes.

The original's `/^[A-Za-z_$][A-Za-z0-9_$]*$/': ECMAScript identifiers admit `$',
and that pattern admits no character above U+007F — so a Unicode letter is quoted
here rather than being taken for one, which is also what ALPHA-CHAR-P would do."
  (and (plusp (length name))
       (let ((first (char-code (char name 0))))
         (or (char= (char name 0) #\_) (char= (char name 0) #\$)
             (<= 65 first 90) (<= 97 first 122)))
       (loop for index from 1 below (length name)
             for code = (char-code (char name index))
             always (or (char= (char name index) #\_) (char= (char name index) #\$)
                        (<= 48 code 57) (<= 65 code 90) (<= 97 code 122)))))

(defun %render-key (name)
  "Render an object key: bare when it is an identifier, quoted otherwise.

Every name stays reachable this way — an exotic one keeps its exact characters
inside the quotes rather than being rewritten into something else."
  (if (%ts-identifier-p name) name (json-stringify name)))

(defun %ts-pad (indent)
  "INDENT levels of two-space indentation."
  (make-string (* 2 indent) :initial-element #\Space))

(defun %ts-whitespace-p (character)
  "Whether CHARACTER is one of the whitespace characters a description collapses.

This is ECMAScript's `\\s', not Common Lisp's, because what the collapse has to
be stable against is the text the original produced: the ASCII controls, the
Unicode space separators, the non-breaking and zero-width no-break spaces, and
the line and paragraph separators."
  (or (member character '(#\Space #\Tab #\Newline #\Return #\Page #\Vt) :test #'char=)
      (member (char-code character) '(#xA0 #x1680 #x2028 #x2029 #x202F #x205F #x3000 #xFEFF))
      (<= #x2000 (char-code character) #x200A)))

(defun %collapse-whitespace (text)
  "TEXT with every run of whitespace folded to one space, and the ends trimmed.

The original collapses and then trims; folding the leading and trailing runs
away in the same pass is the same answer, since a run that only reaches one end
leaves nothing behind either way."
  (with-output-to-string (out)
    (let ((pending nil)
          (started nil))
      (loop for character across text
            do (cond ((%ts-whitespace-p character) (setf pending t))
                     (t (when (and pending started) (write-char #\Space out))
                        (setf pending nil started t)
                        (write-char character out)))))))

(defun %ts-doc-lines (description indent)
  "A one-line JSDoc block for DESCRIPTION, or no lines when there is none.

The prose is collapsed to one line so the generated block does not depend on how
its author wrapped it, and a `*/' inside it is broken up so a description cannot
end the comment early."
  (unless (and (stringp description) (plusp (length description)))
    (return-from %ts-doc-lines '()))
  (let ((collapsed (%collapse-whitespace description)))
    ;; A description that is nothing but whitespace still yields its own comment
    ;; line: the original only refuses a non-string or an empty one, and the
    ;; collapsed text it prints may be empty.
    (list (format nil "~a/** ~a */" (%ts-pad indent)
                  (with-output-to-string (out)
                      (let ((index 0))
                        (loop while (< index (length collapsed))
                              do (let ((character (char collapsed index)))
                                   (if (and (char= character #\*)
                                            (< (1+ index) (length collapsed))
                                            (char= (char collapsed (1+ index)) #\/))
                                       (progn (write-string "*\\/" out) (incf index 2))
                                       (progn (write-char character out) (incf index)))))))))))

;;; ---------------------------------------------------------------------------
;;; One schema node to one TypeScript type
;;; ---------------------------------------------------------------------------

(defun %render-constrained-scalar (node type)
  "Render a validated scalar's CONST or ENUM literal, or the broad TYPE.

`integer' renders as `number', because TypeScript has one number type; a literal
keeps its own JSON spelling, which is the value the caller declared."
  (let ((broad (if (string= type "integer") "number" type)))
    (cond ((%stated-p node "const") (json-stringify (%field node "const")))
          ((%stated-p node "enum")
           (format nil "~{~a~^ | ~}"
                   (loop for value across (%field node "enum") collect (json-stringify value))))
          (t broad))))

(defun %union-or-intersection-p (text)
  "Whether TEXT holds a `|' or `&' at any depth, which is the original's paren test."
  (and (find-if (lambda (character) (or (char= character #\|) (char= character #\&))) text) t))

(defun %render-ts-object (schema indent)
  "Render an object node: its properties, or the record forms when it has none.

An empty `properties' map is not an absent one.  A closed empty object is
`Record<string, never>' — no key is accepted — and an open one is
`Record<string, JsonValue>'; neither is the same as having nothing to say."
  (let* ((open (not (%closed-object-p schema)))
         (entries (%object-entries (%field schema "properties")))
         (required (%field schema "required")))
    (cond
      ((null entries) (if open "Record<string, JsonValue>" "Record<string, never>"))
      (t (let ((body (with-output-to-string (out)
                       (write-string "{" out)
                       (dolist (entry entries)
                         (let ((child (%render-ts-schema (cdr entry) (1+ indent))))
                           (dolist (line (%ts-doc-lines (%field (cdr entry) "description") (1+ indent)))
                             (format out "~%~a" line))
                           (format out "~%~a~a~a: ~a;" (%ts-pad (1+ indent)) (%render-key (car entry))
                                   (if (and (vectorp required)
                                            (position (car entry) required :test #'equal))
                                       ""
                                       "?")
                                   child)))
                       (format out "~%~a}" (%ts-pad indent)))))
           (if open (concatenate 'string body " & Record<string, JsonValue>") body))))))

(defun %render-ts-schema (schema indent)
  "Render an already asserted schema node to its TypeScript type text."
  (let ((one-of (%field schema "oneOf"))
        (type (%field schema "type")))
    (cond
      (one-of (format nil "~{~a~^ | ~}"
                      (loop for branch across one-of
                            collect (%render-ts-schema branch indent))))
      ((null type) "JsonValue")
      ((equal type "object") (%render-ts-object schema indent))
      ((equal type "array")
       (let ((items (%field schema "items")))
         (if (null items)
             "JsonValue[]"
             (let ((child (%render-ts-schema items indent)))
               (if (%union-or-intersection-p child)
                   (concatenate 'string "(" child ")[]")
                   (concatenate 'string child "[]"))))))
      ((member type '("string" "number" "integer" "boolean" "null") :test #'equal)
       (%render-constrained-scalar schema type))
      (t "unknown"))))

(defun json-schema-to-ts (schema &optional (indent 0))
  "Map one JSON-Schema node to a TypeScript type literal.

Every unified schema construct is supported; a malformed or unsupported input —
however hostile — renders as `unknown' rather than signalling, because this text
is assembled into a prompt and a refusal there would be worse than a degraded
declaration.  INDENT is the level nested object members start at."
  (handler-case
      (progn (assert-supported-json-schema schema)
             (%render-ts-schema schema indent))
    (error () "unknown")))

;;; ---------------------------------------------------------------------------
;;; The whole SDK section
;;; ---------------------------------------------------------------------------

(defun %accepts-example-string-p (schema value)
  "Whether SCHEMA is a string node that accepts VALUE as its literal."
  (and (consp schema)
       (equal "string" (%field schema "type"))
       (or (null (%field schema "const")) (equal value (%field schema "const")))
       (or (null (%field schema "enum"))
           (and (vectorp (%field schema "enum"))
                (position value (%field schema "enum") :test #'equal)))))

(defun %render-bash-example (schemas program-format)
  "The `bash' example, rendered only when its literals satisfy the current schema.

The example is text the model may copy, so it is emitted only when the call it
shows would actually validate: a `bash' binding that requires more than the two
arguments shown, or one whose `command' does not admit `pwd', gets no example
rather than a wrong one."
  (let ((bash (find-if (lambda (schema) (equal "bash" (%field schema "name"))) schemas)))
    (when bash
      (let ((parameters (%field bash "parameters")))
        (when (and (consp parameters) (equal "object" (%field parameters "type")))
          (let* ((required (%field parameters "required"))
                 (properties (%field parameters "properties"))
                 (needs-description (and (vectorp required)
                                         (position "description" required :test #'equal))))
            (when (and (or (null required)
                           (loop for name across required
                                 always (or (equal name "command") (equal name "description"))))
                       (%accepts-example-string-p (%field properties "command") "pwd")
                       (or (null needs-description)
                           (%accepts-example-string-p (%field properties "description")
                                                      "Show current directory")))
              (format nil " When no separate `bash` schema is supplied, invoke a declared `bash` binding inside `run_code`:~%~%~
`run_code({ code: \"~a\", description: \"Show current directory\" })`"
                      (if (eq program-format :repl)
                          (format nil "console.log(await tools.bash({ command: 'pwd'~a }))"
                                  (if needs-description ", description: 'Show current directory'" ""))
                          (format nil "return await tools.bash({ command: 'pwd'~a })"
                                  (if needs-description ", description: 'Show current directory'" "")))))))))))

(defun %tool-name-of (schema)
  "SCHEMA's name, or the empty string when it states none.

The original compares `undefined < undefined', which is false and so keeps the
input order; an empty name sorts the same way here."
  (or (%field schema "name") ""))

(defun render-tools-sdk (schemas &key (program-format :function-body))
  "Render the full `tools:sdk' prompt section for the given tool SCHEMAS.

The section is the fixed usage contract plus one `declare const tools' interface
covering every given tool.  It is deterministic: tools are emitted in
lexicographic name order, so an unchanged tool set produces byte-identical text
across assemblies.  The sort is stable, so two schemas sharing a name render in
argument order — the caller's visible-capability map is keyed by name, so the
input never carries a duplicate."
  (let* ((sorted (stable-sort (copy-list schemas) #'string< :key #'%tool-name-of))
         (args-members '())
         (output-members '()))
    ;; Both member lists are PREPENDED and reversed at the end, so each spine is
    ;; consed once per emitted line rather than copied.  A member's description
    ;; lines lead its interface line in the final order, so they are pushed
    ;; before the interface line is.
    (dolist (schema sorted)
      (dolist (line (%ts-doc-lines (%field schema "description") 1))
        (push line args-members))
      (push (format nil "~a~a: ~a;" (%ts-pad 1) (%render-key (%field schema "name"))
                    (json-schema-to-ts (%field schema "parameters") 1))
            args-members)
      (push (format nil "~a~a: ~a;" (%ts-pad 1) (%render-key (%field schema "name"))
                    (json-schema-to-ts (%field schema "output") 1))
            output-members))
    (setf args-members (nreverse args-members))
    (setf output-members (nreverse output-members))
    (flet ((interface-of (name members)
             (format nil "interface ~a {~a}" name
                     (if members (format nil "~%~{~a~^~%~}~%" members) ""))))
      (let ((declaration
              (format nil "~a~%~%~a~%~%~a~%~%~a~%~%~a"
                      (interface-of "ToolArgsMap" args-members)
                      (interface-of "ToolOutputMap" output-members)
                      "type ToolName = keyof ToolOutputMap"
                      "declare class ToolCallError extends Error {
  readonly name: \"ToolCallError\";
  readonly toolName: ToolName;
}"
                      (format nil "declare const tools: {~%  [K in ToolName]: (args: ToolArgsMap[K]) => Promise<ToolOutputMap[K]>;~%}"))))
        (format nil "~a~a~%~%~a~%~%```ts~%~a~%~%~a~%```"
                (ts-sdk-instructions program-format)
                (%render-bash-example sorted program-format)
                (ts-sdk-program-instructions program-format)
                +ts-sdk-json-value+
                declaration)))))
