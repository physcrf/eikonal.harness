;;;; errors.lisp --- the refusals the filesystem vocabulary authors on its own behalf
;;;;
;;;; The refusals fs/fs/src raises on its own behalf.  None of them is a ported
;;;; `throw new Error(…)': the original has no throw at these three sites, because
;;;; `FsError`'s message and code come from the type layer and the service's
;;;; primitives are declared abstract, so both refusals were compile-time-only.
;;;; This port has no type layer and spells an overridable method as a generic
;;;; function whose base method signals, so what the original refused to compile is
;;;; refused at run time here.  Each refusal therefore gets a condition class, the
;;;; collection CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS,
;;;; LLM/DEEPSEEK, LLM/LLM, the two boot modules, SETTINGS, CORDIS, CORE/SCOPE,
;;;; CORE/AGENT, SESSION, UTIL, SANDBOX, and LLM/DEEPSEEK-LLM-API-EXTENSIONS
;;;; already performed for their own modules, and the reports reproduce this port's
;;;; wording exactly: the text is what a surface renders and what a test in this
;;;; system matches with `search'.
;;;;
;;;; One family this file does not touch.  FS-ERROR predates it: a typed,
;;;; code-carrying failure a caller routes on, the port of the original's own
;;;; `FsError' class and of every site that builds one through MAKE-FS-ERROR.  The
;;;; two argument checks INSIDE MAKE-FS-ERROR are not that — they stand in for the
;;;; type layer the port does not have, and they signal before there is a failure
;;;; to classify, which is what makes a malformed argument a programming error
;;;; rather than something a caller routes on.  What is here is the class of
;;;; refusal that had no type, compile-time or otherwise.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     The original has no run-time refusal here at all, so the classes are this
;;;;     port's own vocabulary rather than a ported shape.
;;;;     FS-VOCABULARY-ERROR-CODE is the programmatic tag, on the pattern
;;;;     LLM-VOCABULARY-ERROR-CODE and SESSION-ERROR-CODE already set; no caller
;;;;     parses a report.  The base inherits the bare `error' rather than
;;;;     HARNESS.ERROR for the reason CORE/TOOLS' file header gives, and for one
;;;;     more here: FS-ERROR already extends that root, so a refusal filed beside
;;;;     it would be an FS-ERROR — while MAKE-FS-ERROR's own docstring states that a
;;;;     malformed argument is not one.
;;;;
;;;;   The base is named for what this system is, not for FS-ERROR
;;;;     Every other module's base is `<module>-error'.  Here that name is taken:
;;;;     FS-ERROR is the ported typed failure TYPES.LISP already defines, and it is
;;;;     not this file's.  The base is named after what this system is — the
;;;;     filesystem vocabulary every backend and consumer shares, and the service
;;;;     over it — so the family reads as "the refusals this module authors", which
;;;;     is what the classes under it are.  Two of them name FS-ERROR in their
;;;;     reports because the message does, and neither of them is an FS-ERROR.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     The code refusal interpolates the size of the closed code set, so that
;;;;     count is a slot, set at the call site from the very list the check
;;;;     consulted: one place a message can be wrong instead of two.  It is read
;;;;     there rather than here because TYPES.LISP loads after this file, so its
;;;;     list does not exist yet when this report is compiled.
;;;;
;;;;   Every sentence stays its own class
;;;;     The two argument checks share no template — one demands a non-empty
;;;;     string, the other membership in the closed code set — so neither is the
;;;;     same sentence with another name, and they do not merge.  The abstract
;;;;     method refusal is a third sentence, already the shape SETTINGS, SANDBOX,
;;;;     CORE/AGENT, and SESSION-PERSISTENCE file under their own roots.

(in-package #:eikonal.harness.native.fs)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition fs-vocabulary-error (error)
  ((code :initarg :code :reader fs-vocabulary-error-code))
  (:documentation
   "Base for every refusal the filesystem vocabulary authors itself.

CODE is the stable machine-readable tag — `:FS-ERROR-MESSAGE-NOT-NON-EMPTY-STRING',
`:UNIMPLEMENTED-OPERATION' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.

Not an FS-ERROR: the class extends the bare `error' so that a refusal here stays
outside the typed failure a caller routes on, which is the distinction the
original drew by throwing a plain Error from these sites.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (fs-vocabulary-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Building the typed error
;;; ---------------------------------------------------------------------------

(define-condition fs-error-message-not-non-empty-string-error (fs-vocabulary-error)
  ()
  (:default-initargs :code :fs-error-message-not-non-empty-string)
  (:documentation
   "MAKE-FS-ERROR was handed a message that is not a non-empty string.

An empty string is refused too, because the report a surface renders would then
say nothing at all about the failure it describes.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "FsError message must be a non-empty string" stream))))

(define-condition fs-error-code-outside-vocabulary-error (fs-vocabulary-error)
  ((count :initarg :count :reader fs-error-code-outside-vocabulary-error-count))
  (:default-initargs :code :fs-error-code-outside-vocabulary)
  (:documentation
   "MAKE-FS-ERROR was handed a code the closed set does not hold.

COUNT is the size of that set, read off the very list the check consulted, so the
report names the vocabulary's size rather than a number written down twice.")
  (:report (lambda (condition stream)
             (format stream "FsError code must be one of the ~d filesystem codes"
                     (fs-error-code-outside-vocabulary-error-count condition)))))

;;; ---------------------------------------------------------------------------
;;; The abstract service
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (fs-vocabulary-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "An interface method was called on a filesystem that implements nothing for it.

OBJECT-CLASS is the class the call reached and OPERATION the method's name, each
interpolated exactly as the original interpolated it.  The generic defaults are
here so a backend states which primitives it implements by overriding them and
inherits a refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))
