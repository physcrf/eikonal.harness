;;;; index.lisp --- the PTC execution seam and its exclusion tables
;;;;
;;;; Port of @deepseek-ai/dsh-ptc-runtime (src/index.ts).
;;;;
;;;; The service definition for running one model-written program against host
;;;; async bindings, plus the four portable-identifier exclusion tables every
;;;; backend imports rather than re-declares.  Runtimes know nothing about tools
;;;; or sessions; consumers own those concerns.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   A table is a list of strings plus a predicate
;;;;     `RESERVED_BINDING_GLOBALS' and its peers are `ReadonlySet<string>'
;;;;     upstream, and a backend asks them with `.has'.  A set of strings is a
;;;;     list of strings here with one membership predicate per table, which is
;;;;     what this port already spells a name set with (BOOT.APP-BOOT's
;;;;     `+BOOTSTRAP-NAMES+').  The predicates compare with STRING=, because two
;;;;     equal strings are never EQL and a `member' on the default test would
;;;;     answer NIL for every name in the table.
;;;;
;;;;   DUNDER-MEMBER is anchored with \z rather than $
;;;;     The original is `/^__.+__$/'.  In ECMAScript `$' without the `m' flag
;;;;     matches only at the very end of the input; in PCRE, which is what
;;;;     CL-PPCRE implements, `$' also matches just before a final newline.  A
;;;;     name like `__x__<newline>' would therefore be refused here and accepted
;;;;     upstream.  The port uses `\z', which is PCRE's spelling of "the very
;;;;     end", so the two agree.  `.` matches no newline in either engine.
;;;;
;;;;   The service name is the symbol PTC-RUNTIME, not the string "ptcRuntime"
;;;;     `super(ctx, 'ptcRuntime')' names the service with a string and a
;;;;     consumer reads it as the property `ctx.ptcRuntime'.  This port resolves
;;;;     a service by the name it was registered under, and its convention for a
;;;;     camelCase property is a kebab-case symbol, so the name is
;;;;     +PTC-RUNTIME-SERVICE-NAME+.  A consumer imports that constant rather
;;;;     than writing the spelling twice.
;;;;
;;;;   An abstract property is a generic function
;;;;     `language' and `isolation' are abstract readonly members upstream and
;;;;     `executionInstructions', `sandboxMode', and `timeout' are getters with
;;;;     defaults.  Each is a generic function here: the three with defaults keep
;;;;     them in their base method, and the two without signal, which is what an
;;;;     unimplemented member does in this port.
;;;;
;;;;   There is no asynchrony
;;;;     `run' answers a promise upstream and its value here.  What the promise
;;;;     bought is that a provider may perform I/O before answering, and a
;;;;     synchronous function leaves that same freedom.  Program failures are
;;;;     result fields in both, never a signal out of `run'.
;;;;
;;;;   `AbortSignal' is the timeout package's signal
;;;;     The cancellation field of a request or spec is a
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, read with ABORT-SIGNAL-ABORTED-P and
;;;;     ABORT-SIGNAL-REASON.  The type is named in the docstrings rather than
;;;;     imported, because nothing in this file reads a signal.

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime)

;;; ---------------------------------------------------------------------------
;;; The four exclusion tables
;;; ---------------------------------------------------------------------------
;;; The tables are data and the predicates are the `.has' a backend asks.  Every
;;; backend imports these rather than re-declaring them: one shared set is what
;;; makes the portability promise real, so that a namespace list valid on one
;;; backend is valid on all.

(alexandria:define-constant +reserved-binding-globals+ '("console"
    "__dsh_main__" "__builtins__" "__name__" "__debug__")
  :test #'equalp
  :documentation "Binding globals EVERY backend refuses, because SOME backend owns the slot.

`console' is Node's log capture, and `__dsh_main__' is the Python backend's
bootstrap wrapper; `__builtins__' and `__name__' are its seeded module globals.
One shared set rather than each backend refusing only its own slots keeps the
portability promise real: a caller cannot pick a name that works on Node and
collides on Python, or the reverse.

`__name__' and its peers ARE valid portable identifiers, so the identifier rule
on a binding namespace's global never rejects them, which is why this explicit
set exists.  Error members differ: +DUNDER-MEMBER+ refuses every dunder form
wholesale, while binding globals refuse only the names listed here.

`__debug__' is listed for a different reason than a collision.  CPython compiles
a bare `__debug__' reference to the constant True and rejects any assignment to
the name at COMPILE time, so an injected global under that name is unreachable
from the program: accepted by validation, unusable on the Python backend, which
is exactly the split the shared set exists to prevent.")

(defun reserved-binding-global-p (name)
  "Whether NAME is a binding global every backend refuses."
  (and (member name +reserved-binding-globals+ :test #'string=) t))

(alexandria:define-constant +reserved-error-members+ '("name" "message" "stack"
    "args" "with_traceback" "add_note")
  :test #'equalp
  :documentation "Error-class member names EVERY backend refuses, as one shared contract.

The JavaScript `Error' exclusions (`name', `message', `stack') and Python's
exception-protocol members (`args', `with_traceback', `add_note') are listed by
name; dunder-form names are refused wholesale by +DUNDER-MEMBER+ instead —
several are constrained CPython descriptors whose `setattr' raises while
constructing the rejection, and the exact set is an interpreter version detail.
Any other non-empty own property name is accepted everywhere.")

(defun reserved-error-member-p (name)
  "Whether NAME is an error-class member name every backend refuses."
  (and (member name +reserved-error-members+ :test #'string=) t))

(defparameter +dunder-member+
  (cl-ppcre:create-scanner "^__.+__\\z")
  "The dunder form (`__x__', non-empty middle), as a scanner over the whole name.

Object-protocol slots in Python, refused as error members on every backend.  The
empty middle is not a real CPython dunder, so `__' and `____' do not match, and a
single character between the pairs is the shortest real dunder form.

The anchor is `\\z' rather than `$' — see this file's header for why.")

(defun dunder-member-p (name)
  "Whether NAME is a dunder-form name."
  (and (cl-ppcre:scan +dunder-member+ name) t))

(alexandria:define-constant +portable-reserved-words+ '(
    ;; ECMAScript reserved words and reserved-in-strict-mode names.
    "await" "break" "case" "catch" "class" "const" "continue" "debugger"
    "default" "delete" "do" "else" "enum" "export" "extends" "false" "finally"
    "for" "function" "if" "import" "in" "instanceof" "new" "null" "return"
    "super" "switch" "this" "throw" "true" "try" "typeof" "var" "void" "while"
    "with" "yield" "let" "static" "implements" "interface" "package" "private"
    "protected" "public" "arguments" "eval"
    ;; Python 3.x keywords and soft keywords not already above.  `type' and `_'
    ;; are soft keywords: legal names in practice, reserved here for safety.
    "False" "None" "True" "and" "as" "assert" "async" "def" "del" "elif"
    "except" "from" "global" "is" "lambda" "nonlocal" "not" "or" "pass"
    "raise" "match" "type" "_")
  :test #'equalp
  :documentation "Reserved words of every portable target language, as one union.

ECMAScript ∪ Python, refused as a binding namespace's global and as an error-class
name by all backends, one per language: the released TypeScript Node process and
the experimental, private CPython subprocess.  A per-language check would let
`lambda' pass the TypeScript backend and fail the Python one, which is what the
portable-identifier contract forbids.  Extending the seam with a new language
means widening this union — a breaking review of existing binding names, by
design.")

(defun portable-reserved-word-p (name)
  "Whether NAME is a reserved word of any portable target language."
  (and (member name +portable-reserved-words+ :test #'string=) t))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defconstant +ptc-runtime-service-name+ 'ptc-runtime
  "The name this service registers under.

The original names it with the string \"ptcRuntime\", which is the property a
consumer reaches.  A symbol is what this port's service names are, and a consumer
imports this constant rather than writing the spelling a second time.")

(cordis:defservice ptc-runtime (cordis:service)
    ()
  :documentation
  "One PTC execution backend, as a consumer and a deployment see it.

Subclass it, implement RESOLVE and RUN plus the two abstract descriptors, and load
the subclass as a plugin.  One implementation per context: a second load fails,
the framework's standard duplicate-service behavior.

Program, budget, abort, and substrate failures resolve in the result; only
service-definition contract misuse signals.  An implementation bridges
structured-cloneable bindings, materializes each declared namespace rejection
class, treats programs as hostile peers, isolates runs from one another, and
terminates and awaits in-flight runs during disposal.")

(defmethod initialize-instance :before ((runtime ptc-runtime)
                                        &key name &allow-other-keys)
  "Pin the name every backend registers under, whatever the backend is called.

The original hardcodes `'ptcRuntime'` in the base constructor, so a subclass that
calls `super` is registered under it no matter what the subclass is named.  A
DEFSERVICE class would instead register under its own name, which would make a
backend reachable only as `my-runtime` and would leave a consumer that reads
+PTC-RUNTIME-SERVICE-NAME+ unable to find any provider at all.

The name has to be pinned here rather than in an :AFTER method.  CLOS runs :AFTER
methods least-specific first, so SERVICE's own :AFTER — the one that registers —
runs before any :AFTER written on a subclass, which would be too late.  A :BEFORE
method on the base class runs ahead of every :AFTER, and a slot set there is not
overwritten by the slot's initform later in the same INITIALIZE-INSTANCE.

The caller's NAME is read from the keyword arguments rather than from the slot,
because a :BEFORE method runs before the slot initargs are stored, so the slot is
still unbound there.  An explicit :NAME is left alone."
  (unless name
    (setf (cordis:service-name runtime) +ptc-runtime-service-name+)))

(defun %unimplemented (runtime operation)
  "Report that RUNTIME implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of runtime))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; What a deployment can tell apart
;;; ---------------------------------------------------------------------------

(defgeneric ptc-runtime-program-format (runtime)
  (:documentation
   "Whether RUNTIME evaluates a program as a function body, a REPL, or a script.

`:FUNCTION-BODY' means the program may `return` a result and is type-stripped;
`:REPL' means it is evaluated as a program and prints its output; `:SCRIPT' means
it is evaluated as a sequence of statements with top-level await and no `return'
position.  The value selects the model-facing syntax contract and the `run_code`
schema flavor, so a runtime whose evaluation differs MUST override this reader
rather than let the model be told about a `return` position it does not have.")
  (:method ((runtime t))
    (declare (ignore runtime))
    :function-body))

(defgeneric ptc-runtime-retains-state (runtime)
  (:documentation
   "Whether RUNTIME keeps memory between one program and the next.

The base answer is NIL: a per-call runtime starts each program clean.  A provider
that keeps state for the state owner overrides this and continues to implement
RELEASE, which is what the original's `retainsState' getter plus `release(owner)'
pair states.  Consumers ask this reader instead of inferring retention from
`PROGRAM-FORMAT', because `:REPL' and `:SCRIPT' do not by themselves say whether
the backend keeps memory.")
  (:method ((runtime t))
    (declare (ignore runtime))
    nil))

(defgeneric ptc-runtime-language (runtime)
  (:documentation
   "The source language PTC-RUNTIME-RUN expects a program to be written in.

A lowercase identifier.  Informational, not gating: a consumer that generates
language-specific presentation (typed SDK stubs, usage instructions) switches on
it and fails loud on a language it cannot present.  Well-known values are
\"typescript\" and \"python\", the two the tool layer presents; the TypeScript
backend is released, the Python backend is experimental and private.")
  (:method ((runtime ptc-runtime))
    (%unimplemented runtime 'language)))

(defgeneric ptc-runtime-isolation (runtime)
  (:documentation
   "The execution substrate RUNTIME uses, as a lowercase identifier.

Informational, not gating: a descriptor so deployments and diagnostics can tell
backends apart, not a security claim.  Well-known values are \"worker-thread\",
\"process\", and \"container\".")
  (:method ((runtime ptc-runtime))
    (%unimplemented runtime 'isolation)))

(defgeneric ptc-runtime-execution-instructions (runtime)
  (:documentation
   "Provider-owned program usage guidance, for consumers to present alongside the
source language, or an empty string when the provider offers none.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    ""))

(defgeneric ptc-runtime-sandbox-mode (runtime)
  (:documentation
   "The deployment file-policy mode RUNTIME confines with, or NIL.

NIL means the provider has no confinement support at all, which is a capability
fact rather than a policy choice.  Otherwise one of :READ-ONLY,
:WORKSPACE-WRITE, or :DANGER-FULL-ACCESS, the original's `SandboxMode'.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    nil))

(defgeneric ptc-runtime-timeout (runtime)
  (:documentation
   "The configured numeric elapsed-time defaults and cap, or NIL.

A plist (:default-ms N :max-ms N), or NIL when the provider supports no per-call
timeout override.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    nil))

;;; ---------------------------------------------------------------------------
;;; One program
;;; ---------------------------------------------------------------------------

(defgeneric ptc-runtime-resolve (runtime request)
  (:documentation
   "Resolve supported options and provider defaults before execution.

REQUEST is the caller's input, a plist:

  (:program TEXT
   :bindings #(NAMESPACE…)
   [:cwd TEXT] [:timeout-ms N|NIL] [:sandbox-policy PLIST] [:signal SIGNAL])

PROGRAM is the source, in RUNTIME's PTC-RUNTIME-LANGUAGE.  It runs as the body of
an async function: top-level await and return are available, and the completion
value becomes the result's :VALUE.

BINDINGS is a vector of namespace plists, each
(:global TEXT :functions TABLE [:error-class PLIST]).  GLOBAL is the identifier
the program sees: it must match the language-portable subset
`[A-Za-z_][A-Za-z0-9_]*' and no language's reserved words (+PORTABLE-RESERVED-
WORDS+), so the same namespace list works against every backend — a JavaScript-
only spelling like `$tools' is refused by design, not just by the Python backend.
A name that satisfies the identifier rule but names a backend-owned slot
(+RESERVED-BINDING-GLOBALS+) is refused everywhere too.  FUNCTIONS is a hash
table, tested with EQUAL, whose keys are the exact names the program calls and
whose values are functions of one argument (the args plist) answering a lossless
JSON value; names like `__proto__' or `constructor' are ordinary own properties.
ERROR-CLASS, when given, is (:name TEXT :member-name-property TEXT) and declares
a program-visible typed rejection for the namespace: the runtime injects a real
error constructor under :NAME, rejected member calls become its instances, and
the member name is exposed through :MEMBER-NAME-PROPERTY.  Both strings follow
the same portable-identifier rule, and the property name is refused when it is in
+RESERVED-ERROR-MEMBERS+ or a dunder form.

CWD is the working directory in the mounted filesystem and subprocess execution
world.  TIMEOUT-MS is the elapsed execution budget in milliseconds: omitting it
uses provider defaults, and NIL requests no deadline.  SANDBOX-POLICY is the
resolved authority for this execution; a provider without confinement refuses an
explicit policy.  SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that aborts the run:
the runtime stops the program hard, even mid-loop, and resolves with a failure of
kind :ABORT.  In-flight binding calls are the CALLER's to settle — the runtime
only stops asking.

Answers the spec PTC-RUNTIME-RUN takes, which is REQUEST with :CWD an absolute
directory, :TIMEOUT-MS a positive finite budget after provider capping or NIL for
no deadline, and every unsupported choice either removed or refused.  Signals
when an explicit choice is invalid or unsupported by this provider.")
  (:method ((runtime ptc-runtime) request)
    (declare (ignore request))
    (%unimplemented runtime 'resolve)))

(defgeneric ptc-runtime-run (runtime spec)
  (:documentation
   "Execute SPEC and answer the run's outcome.

SPEC is PTC-RUNTIME-RESOLVE's answer, so it never carries a missing directory or
deadline choice.

The outcome is a plist, and a program's failure is a FIELD on it rather than a
signal out of this method — reporting a failed program is the caller's job, not
an exception path:

  (:logs #(TEXT…) [:value JSON] [:sandbox PLIST] [:error PLIST])

:LOGS is the captured text, one entry per emission; each source channel preserves
emission order and interleaving across independent channels is backend-dependent.
:VALUE is the program's completion value (its top-level return), present when it
ran to completion and the value crossed the runtime's lossless-JSON boundary;
invalid or over-limit completions fail the run instead of substituting a rendered
string, so a failed or value-less run leaves it absent.  :SANDBOX, when the
provider enforces file policy, is (:mode MODE :denied BOOLEAN [:enforcement X]):
the file-effect mode used, whether program failure text matched backend
diagnostics (not enforcement proof or an exhaustive denial record), and the
completeness the confining backend reported, which is absent for full access.

:ERROR, present exactly when the run failed, is (:kind KEYWORD :message TEXT).
MESSAGE is human-readable detail suitable for feeding back to a model to
self-correct, and :KIND is one of the eight orthogonal outcomes, reported
independently because a budget expiry is not an exception and an abort is not a
timeout:

  :EXCEPTION           the program threw, or failed to parse or transform
  :TIMEOUT             an implementation-owned budget expired; MESSAGE says which
  :ABORT               the request's signal fired
  :WORKER-EXIT         the execution substrate died without settling (e.g. OOM)
  :INVALID-OUTPUT      the completion value was not lossless JSON
  :OUTPUT-LIMIT        the serialized logs, value, or diagnostic exceeded the cap
  :PROTOCOL            the program sent invalid or over-budget control traffic
  :SANDBOX-UNAVAILABLE required confinement could not be established")
  (:method ((runtime ptc-runtime) spec)
    (declare (ignore spec))
    (%unimplemented runtime 'run)))
