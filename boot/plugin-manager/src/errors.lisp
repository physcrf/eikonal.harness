;;;; errors.lisp --- the refusals the plugin manager authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' site in
;;;; packages/boot/plugin-manager/src.  The original throws an undifferentiated
;;;; `Error' there, so the only thing a caller can match is the wording.  The
;;;; refusal gets a condition class here, the collection the sibling modules
;;;; already performed, and its report reproduces that wording exactly.
;;;;
;;;; This file does not touch the two classes that predate it —
;;;; MANAGEMENT-FAILURE and INVALID-INSTALL-SPEC-ERROR.  MANAGEMENT-FAILURE is
;;;; the localizable rejection a caller renders from its code, and
;;;; INVALID-INSTALL-SPEC-ERROR refuses a spec before a package manager sees it;
;;;; both already answer "what kind of refusal is this".  What is here is the one
;;;; refusal that had no type at all: a patch layer that is not the list of patch
;;;; entries the manager is about to edit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the class is new information
;;;;     rather than a ported shape.  PLUGIN-MANAGER-ERROR-CODE is the
;;;;     programmatic tag, on the pattern the sibling modules set; no caller
;;;;     parses a report.  The base inherits the bare `error' for the reason the
;;;;     sibling modules' files give, and is named for the module because neither
;;;;     of the two pre-existing conditions is a common root.
;;;;   A report is derived from the condition's own slots
;;;;     The refusal names the file it refused, so that is a slot and the report
;;;;     is computed from it, which is SESSION-PERSISTENCE's reading: one place a
;;;;     message can be wrong instead of two.
;;;;
;;;; One class is a family of one.  The other two boot systems' bare errors are
;;;; collected in EIKONAL.HARNESS.BOOT.APP-BOOT's own family, and this site cannot join them:
;;;; it is the manager's sentence, prefixed `plugin-manager:', and the manager is
;;;; its own module with its own refusals.  A shared base with a single subclass
;;;; is still the shape every sibling module uses, so it is kept rather than
;;;; flattened into a lone class on `error'.

(in-package #:eikonal.harness.boot.plugin-manager)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition plugin-manager-error (error)
  ((code :initarg :code :reader plugin-manager-error-code))
  (:documentation
   "Base for every refusal this plugin manager authors itself, other than the
rejections MANAGEMENT-FAILURE and INVALID-INSTALL-SPEC-ERROR already carry.

CODE is the stable machine-readable tag and is what a caller routes on.  Every
subclass reports the wording the original threw, so a surface that renders this
family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (plugin-manager-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The profile patch layer
;;; ---------------------------------------------------------------------------

(define-condition patch-layer-shape-error (plugin-manager-error)
  ((file :initarg :file :reader patch-layer-shape-error-file))
  (:default-initargs :code :patch-layer-shape)
  (:documentation
   "A patch layer about to be edited is not a list of patch entries.

FILE is the layer's path.  The layer is re-read here through the boot glue's own
reader before the manager edits it, and a file that reader leaves as something
other than a list of rows cannot be edited without destroying it.")
  (:report (lambda (condition stream)
             (format stream "plugin-manager: profile patch ~a must be a list of patch entries"
                     (patch-layer-shape-error-file condition)))))