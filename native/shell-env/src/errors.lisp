;;;; errors.lisp --- the refusals the shell environment registry authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `shell/shell-env/src/index.ts'.
;;;; Upstream writes eight of them, all bare, and a surface matches them by their
;;;; sentences alone.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  SHELL-ENV-ERROR-CODE is the
;;;;     programmatic tag, on the pattern TERMINAL-ERROR-CODE and
;;;;     PERSISTENT-BASH-ERROR-CODE set, and no caller parses a report.  The base
;;;;     inherits the bare `error' for the reason SUBPROCESS/SUBPROCESS's file
;;;;     header gives.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names the values the caller needs keeps them in slots and
;;;;     computes the report from them, the reading TERMINAL-ERROR settled on: one
;;;;     place a message can be wrong.  The contributor name, the offending key, and
;;;;     the other owner all survive, so a case that matches an upstream fragment
;;;;     still reads the same sentence.

(in-package #:eikonal.harness.native.shell-env)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition shell-env-error (error)
  ((code :initarg :code :reader shell-env-error-code))
  (:documentation
   "Base for every refusal the shell environment registry authors itself.

CODE is the stable machine-readable tag — `:DUPLICATE-CONTRIBUTOR',
`:RESERVED-KEY', `:UNDECLARED-KEY' — and is what a caller routes on.  Every
subclass reports the wording the original threw.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (shell-env-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(define-condition empty-contributor-name-error (shell-env-error)
  ()
  (:default-initargs :code :empty-contributor-name)
  (:documentation
   "A contributor's name is blank, so no diagnostic and no duplicate test could
name it.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "bash env contributor name must be non-empty"))))

(define-condition duplicate-contributor-error (shell-env-error)
  ((name :initarg :name :reader duplicate-contributor-error-name))
  (:default-initargs :code :duplicate-contributor)
  (:documentation
   "A contributor is already registered under NAME.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" is already registered"
                     (duplicate-contributor-error-name condition)))))

(define-condition invalid-bash-env-key-error (shell-env-error)
  ((contributor :initarg :contributor
                :reader invalid-bash-env-key-error-contributor)
   (key :initarg :key :reader invalid-bash-env-key-error-key))
  (:default-initargs :code :invalid-key)
  (:documentation
   "A contributor declared a key that is not a managed `DSH_*' variable name.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" declared invalid key \"~a\""
                     (invalid-bash-env-key-error-contributor condition)
                     (invalid-bash-env-key-error-key condition)))))

(define-condition reserved-bash-env-key-error (shell-env-error)
  ((contributor :initarg :contributor
                :reader reserved-bash-env-key-error-contributor)
   (key :initarg :key :reader reserved-bash-env-key-error-key))
  (:default-initargs :code :reserved-key)
  (:documentation
   "A contributor tried to own a key the registry itself owns.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" cannot own reserved key \"~a\""
                     (reserved-bash-env-key-error-contributor condition)
                     (reserved-bash-env-key-error-key condition)))))

(define-condition blank-variable-description-error (shell-env-error)
  ((contributor :initarg :contributor
                :reader blank-variable-description-error-contributor)
   (key :initarg :key :reader blank-variable-description-error-key))
  (:default-initargs :code :blank-description)
  (:documentation
   "A contributor declared a key without a description, so the model would be told
nothing about the fact.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" must describe \"~a\""
                     (blank-variable-description-error-contributor condition)
                     (blank-variable-description-error-key condition)))))

(define-condition bash-env-key-conflict-error (shell-env-error)
  ((key :initarg :key :reader bash-env-key-conflict-error-key)
   (owner :initarg :owner :reader bash-env-key-conflict-error-owner)
   (contributor :initarg :contributor
                :reader bash-env-key-conflict-error-contributor))
  (:default-initargs :code :key-conflict)
  (:documentation
   "Two contributors claim the same key, so ownership would be ambiguous.")
  (:report (lambda (condition stream)
             (format stream "bash env key \"~a\" is already owned by contributor \"~a\"; ~
                             contributor \"~a\" cannot also own it"
                     (bash-env-key-conflict-error-key condition)
                     (bash-env-key-conflict-error-owner condition)
                     (bash-env-key-conflict-error-contributor condition)))))

;;; ---------------------------------------------------------------------------
;;; Collection
;;; ---------------------------------------------------------------------------

(define-condition undeclared-bash-env-key-error (shell-env-error)
  ((contributor :initarg :contributor
                :reader undeclared-bash-env-key-error-contributor)
   (key :initarg :key :reader undeclared-bash-env-key-error-key))
  (:default-initargs :code :undeclared-key)
  (:documentation
   "A contributor returned a value for a key it never declared, so the value could
reach the child without a description ever being shown.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" returned undeclared key \"~a\""
                     (undeclared-bash-env-key-error-contributor condition)
                     (undeclared-bash-env-key-error-key condition)))))

(define-condition non-string-bash-env-value-error (shell-env-error)
  ((contributor :initarg :contributor
                :reader non-string-bash-env-value-error-contributor)
   (key :initarg :key :reader non-string-bash-env-value-error-key))
  (:default-initargs :code :non-string-value)
  (:documentation
   "A contributor returned a value that is not a string for a declared key.")
  (:report (lambda (condition stream)
             (format stream "bash env contributor \"~a\" returned a non-string value for \"~a\""
                     (non-string-bash-env-value-error-contributor condition)
                     (non-string-bash-env-value-error-key condition)))))
