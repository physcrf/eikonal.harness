;;;; index.lisp --- the bundled `dsh-badge' skill provider
;;;;
;;;; Port of `skill-badge/src/index.ts'.  The plugin registers one borrowed
;;;; provider on the skills registry; the provider answers a single candidate and
;;;; loads its body from the shipped asset, so the badge skill is available to a
;;;; deployment without a filesystem scan.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Assets are located through ASDF, not `import.meta.url'
;;;;     The original resolves `../assets/' from its own module URL.  This port
;;;;     resolves the same directory from this system's definition, so the asset
;;;;     paths a candidate and a definition carry are the ones a deployment that
;;;;     loaded the system actually has.
;;;;   `readFile' is UIOP:READ-FILE-STRING
;;;;     The body is read synchronously, once per load, exactly as the original
;;;;     awaits `readFile' once per `get'.
;;;;   The provider states its name with a default initarg
;;;;     `provider.name' is a class field upstream; here it is the inherited
;;;;     SKILL-PROVIDER slot's default, because the name is fixed for this
;;;;     provider and a caller cannot vary it.

(in-package #:eikonal.harness.skill.skill-badge)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defparameter +skill-badge-plugin-name+ "skill-badge"
  "The Cordis plugin name, for Loader diagnostics and the plugin spec.")

(defparameter +skill-badge-provider-name+ "dsh-badge"
  "The provider identity recorded on every candidate and definition.")

(defparameter +skill-badge-skill-name+ "dsh-badge"
  "The one skill this provider publishes.")

(defparameter +skill-badge-description+
  "Add the official “powered by dsh” badge to documents, pull requests, merge requests, and other content produced with DeepSeek Harness. Use whenever creating a pull request or merge request. Also use when the user asks for a dsh badge, powered-by-dsh attribution, or a reusable dsh badge asset or snippet."
  "The model-facing description, verbatim from the original.")

(defparameter +skill-badge-inject+
  (list +skills-service-name+)
  "The services whose presence gates activation: the skill registry it registers on.")

;;; ---------------------------------------------------------------------------
;;; The shipped assets
;;; ---------------------------------------------------------------------------

(defun assets-directory ()
  "The directory holding the bundled badge assets, as a namestring."
  (namestring (asdf:system-relative-pathname "eikonal.harness.skill.skill-badge" "assets/")))

(defun skill-body-path ()
  "The bundled `dsh-badge.md' body, as a namestring."
  (namestring (asdf:system-relative-pathname "eikonal.harness.skill.skill-badge"
                                             "assets/dsh-badge.md")))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defun make-badge-candidate ()
  "The one catalog entry this provider publishes."
  (make-skill-candidate
   :name +skill-badge-skill-name+
   :description +skill-badge-description+
   :invocation (make-skill-invocation-policy :model-invocable t :user-invocable t)
   :provider +skill-badge-provider-name+
   :source "bundled"
   :resource-base (make-skill-directory-base (assets-directory))
   :rank +bundled-skill-rank+
   :locator (list :path (skill-body-path))))

(defclass badge-skill-provider (skill-provider)
  ()
  (:default-initargs :name +skill-badge-provider-name+)
  (:documentation
   "The bundled badge provider: one fixed candidate, loaded from the shipped body.

A fresh instance per registration is the original's `() => provider'; the
provider holds no per-registration state, because its catalog never changes and
its body is re-read on every load."
   ))

(defmethod skill-provider-list ((provider badge-skill-provider) options)
  "Answer the single bundled candidate as the complete-array shorthand.

The original resolves `[CANDIDATE]'; there is no watcher whose startup failure
could make this observation incomplete."
  (declare (ignore options))
  (vector (make-badge-candidate)))

(defmethod skill-provider-get ((provider badge-skill-provider) candidate options)
  "Load the bundled body for CANDIDATE."
  (declare (ignore options))
  (make-skill-definition
   :name +skill-badge-skill-name+
   :description +skill-badge-description+
   :invocation (skill-summary-invocation candidate)
   :provider (skill-provider-name provider)
   :source "bundled"
   :resource-base (make-skill-directory-base (assets-directory))
   :path (getf (skill-candidate-locator candidate) :path)
   :content (uiop:read-file-string (skill-body-path))))

;;; ---------------------------------------------------------------------------
;;; The installer and the plugin
;;; ---------------------------------------------------------------------------

(defun apply-skill-badge (ctx)
  "Register the bundled badge provider on CTX's skills registry and answer NIL."
  (let ((registry (cordis:context-get ctx +skills-service-name+)))
    (skill-registry-register-provider
     registry ctx
     (lambda (control)
       (declare (ignore control))
       (make-instance 'badge-skill-provider)))
    nil))

(cordis:defplugin-class skill-badge () ()
  :inject +skill-badge-inject+)

(defmethod cordis:activate ((plugin skill-badge) scope)
  "Register the bundled `dsh-badge' skill provider.

The inject list makes activation conditional on the skill registry the provider
registers on; the provider's own context effect removes it with the fiber."
  (declare (ignore scope))
  (apply-skill-badge (cordis:lifecycle-plugin-ctx plugin)))
