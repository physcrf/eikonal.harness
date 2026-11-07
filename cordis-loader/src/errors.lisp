;;;; errors.lisp --- the refusals the loader authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; @deepseek-ai/cordis-plugin-loader's src.  The original throws an
;;;; undifferentiated `Error' at every one of them, so the only thing a caller can
;;;; match is the wording.  Each refusal therefore gets a condition class here,
;;;; the collection CORDIS already performed for property access and CORE/SESSION,
;;;; CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS, LLM/DEEPSEEK, LLM/LLM, and
;;;; the other modules for their own, and the reports reproduce that wording
;;;; exactly: the text is what a surface renders and what every test in this
;;;; module matches with `search'.
;;;;
;;;; The include's own refusals live in CORDIS-INCLUDE's family, not here, even
;;;; though an include is a kind of entry tree: they are the file-backed subtree's
;;;; sentences, and this file is the loader's own.  Two sites in ENTRIES forward
;;;; the condition they caught — `(error condition)' — and those stay outside the
;;;; family, because a forwarded condition is the one that was caught, not a
;;;; refusal this file authors.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  LOADER-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE already set; no caller
;;;;     parses a report.  The base inherits the bare `error' rather than any
;;;;     CORDIS condition, because the refusal is this module's own and the base is
;;;;     named for the module, as every sibling module's base is.
;;;;   A report is derived from the condition's own slots
;;;;     Every refusal that names something — the id that could not be resolved,
;;;;     the service whose isolate label was malformed, the plugin name and the
;;;;     stack it was imported from — names a value the caller needs, so that value
;;;;     is a slot and the report is computed from it, which SESSION-PERSISTENCE's
;;;;     reading: one place a message can be wrong instead of two.  The two
;;;;     refusals that name nothing hold no slot for the reason their sentences
;;;;     give.
;;;;   One class for the two sites that resolve an id
;;;;     ENTRY-TREE-RESOLVE refuses with one sentence, "cannot resolve entry ~a",
;;;;     from two places: a nested part whose entry has no subtree, and the final
;;;;     lookup that found nothing.  The only thing that differs between them is
;;;;     the id the message names, so the id is a slot and there is one class,
;;;;     which is LLM-DEEPSEEK's reading of its option names.  Where the sentence
;;;;     itself differs the classes stay apart: "entry ~a is not a group" and "a
;;;;     group must be loaded from an entry" are each their own sentence in the
;;;;     text a caller reads.

(in-package #:cordis-loader)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition loader-error (error)
  ((code :initarg :code :reader loader-error-code))
  (:documentation
   "Base for every refusal the loader authors itself.

CODE is the stable machine-readable tag — `:entry-resolve', `:not-a-group',
`:group-without-entry', `:isolate-label', `:shared-env', `:plugin-resolve' — and
is what a caller routes on.  Every subclass reports the wording the original
threw, so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (loader-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Resolving entries
;;; ---------------------------------------------------------------------------

(define-condition entry-resolve-error (loader-error)
  ((id :initarg :id :reader entry-resolve-error-id))
  (:default-initargs :code :entry-resolve)
  (:documentation
   "An id names no entry, or names one whose subtree does not hold the rest of it.

ID is the qualified id that was being resolved.  One class for the two sites
because the sentence is one sentence at both, a nested part that has no subtree
and the final lookup that found nothing.")
  (:report (lambda (condition stream)
             (format stream "cannot resolve entry ~a"
                     (entry-resolve-error-id condition)))))

(define-condition not-a-group-error (loader-error)
  ((id :initarg :id :reader not-a-group-error-id))
  (:default-initargs :code :not-a-group)
  (:documentation
   "An id resolved to an entry that carries no group.

ID is that entry's id.  Distinct from ENTRY-RESOLVE-ERROR because the entry was
found and simply has no group to create into, which is a different thing a caller
reads.")
  (:report (lambda (condition stream)
             (format stream "entry ~a is not a group"
                     (not-a-group-error-id condition)))))

(define-condition group-without-entry-error (loader-error)
  ()
  (:default-initargs :code :group-without-entry)
  (:documentation
   "A GROUP was initialized outside any entry's fiber.

A group mounts into the tree of the entry that owns its fiber, so without one
there is no tree to mount into.  The sentence names no value, so the class holds
none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "a group must be loaded from an entry"))))

;;; ---------------------------------------------------------------------------
;;; Isolating services
;;; ---------------------------------------------------------------------------

(define-condition isolate-label-error (loader-error)
  ((name :initarg :name :reader isolate-label-error-name)
   (label :initarg :label :reader isolate-label-error-label))
  (:default-initargs :code :isolate-label)
  (:documentation
   "An :isolate entry maps a service to something other than T or a string.

NAME is the service, and LABEL is the value that was refused, printed with `~s'
as the original printed it.  NIL already means \"not isolated\" before this point,
so only a third kind of value reaches here.")
  (:report (lambda (condition stream)
             (format stream "the :isolate label for ~a must be T or a string, got ~s"
                     (isolate-label-error-name condition)
                     (isolate-label-error-label condition)))))

;;; ---------------------------------------------------------------------------
;;; Loading the environment and plugins
;;; ---------------------------------------------------------------------------

(define-condition shared-env-error (loader-error)
  ()
  (:default-initargs :code :shared-env)
  (:documentation
   "CORDIS_SHARED is set, and this port has no JSON reader to parse it.

The original reads that variable as a JSON document a parent process leaves for
its children.  A port has no JSON reader here, and a set variable that is
silently dropped is worse than a loud refusal, so it is reported and the caller
is told to pass the data with the loader's :ENV-DATA initarg instead.  The
sentence names no value — the variable is what it names — so the class holds
none.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "CORDIS_SHARED is set, and this port has no JSON reader to parse it; ~
              pass the data with the loader's :ENV-DATA initarg instead"))))

(define-condition plugin-resolve-error (loader-error)
  ((name :initarg :name :reader plugin-resolve-error-name)
   (detail :initarg :detail :reader plugin-resolve-error-detail)
   (outer-stack :initarg :outer-stack :reader plugin-resolve-error-outer-stack))
  (:default-initargs :code :plugin-resolve)
  (:documentation
   "A plugin name could not be resolved to a plugin object.

NAME is the name that was imported, DETAIL says what was wrong with it or is NIL
when the name simply matched nothing, and OUTER-STACK is the importing entry's id
chain, spliced into the message as the original spliced the stack of the error it
composed around a failed import.  The slots are kept apart rather than rendered
into one string at the call site, so the report is the only place the message is
assembled.")
  (:report (lambda (condition stream)
             (format stream "cannot resolve plugin ~s~@[ (~a)~]~@[~%~{~a~%~}~]"
                     (plugin-resolve-error-name condition)
                     (plugin-resolve-error-detail condition)
                     (plugin-resolve-error-outer-stack condition)))))
