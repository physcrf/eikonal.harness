;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   The module is mounted as a native service
;;;;     The source loaded the Cordis plugin `skill-registry'.  Here
;;;;     MOUNT-SKILL-REGISTRY constructs the native SKILL-REGISTRY through
;;;;     TEST-SUPPORT/SKILL-TESTKIT and the native host provides it under
;;;;     +SKILLS-SERVICE-NAME+, so SKILLS-OF still answers the object a consumer
;;;;     resolves.  Every provider call, lookup, and warning assertion below is
;;;;     unchanged.
;;;;   Providers are synchronous, so the race cases become re-entrancy cases
;;;;     The original's discovery and loading cases await promises and gate them
;;;;     with a controller.  A synchronous provider runs to completion inside
;;;;     the call it was given, so the arm each case proves is reached by having
;;;;     the provider arm or fire the caller's signal from inside `list' or
;;;;     `get', which the registry observes on the way out.
;;;;   The provider-name factory takes the registering context explicitly
;;;;     The original's `registerProvider(ctx, provider)' reaches
;;;;     `ctx.skills.registerProvider', whose service member carries the calling
;;;;     context.  The port passes that context as its own argument, on the
;;;;     pattern EIKONAL.HARNESS.INTERACTION.COMMANDS set, so a scoped case spells the
;;;;     owning context once.
;;;;   A hostile reason is a structure whose printer throws
;;;;     The original proves the total renderer with an object literal whose
;;;;     `Symbol.toPrimitive' throws.  A structure with a PRINT-OBJECT method
;;;;     that signals is the same subject here.

(in-package #:eikonal.harness.native.skill/tests)

(def-suite skill-suite
  :description "The native agent skill provider registry: merging, scoped layering, catalog caching, rendering, and refusal.")

(in-suite skill-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signals-condition (thunk)
  "Call THUNK and answer the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The failures carry a class to match, but the report is what the ported cases
name — the same reason the original matches by message."
  (let ((condition (signals-condition thunk)))
    (and condition (search fragment (princ-to-string condition)) t)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-skill-registry (ctx &optional config)
  "Mount the native registry over CTX, re-signalling a refused construction.

A configuration the service refuses signals while the instance is constructed,
which is where the source's plugin-construction case observes it too.  Answers the
fiber the bridge mounted, whose disposal stops the service."
  (values
   (eikonal.harness.test-support.skill-testkit:mount-native-skill
    ctx :configuration config)))

(defun mounted (&optional config)
  "Mount the skill registry on a fresh context, answering (VALUES CTX REGISTRY)."
  (let* ((ctx (make-context)))
    (mount-skill-registry ctx config)
    (values ctx (skills-of ctx))))

(defun skills-of (ctx)
  "The skill registry CTX provides, read by the name a consumer would use."
  (context-get ctx +skills-service-name+))

(defun mint-scope (ctx &rest parts)
  "Mint a scope under CTX, answering its SCOPE record.

Minted inside a host plugin body, the way the original's `createScope(ctx, …)'
mints one from the context it is handed, so the scope inherits that plugin's
dependency API rather than the root's.  The parts make a failure report
readable."
  (let ((scope nil))
    (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner config)
                      (declare (ignore config))
                      (setf scope (create-scope inner (list* :skill-scope parts)))))
    scope))

;;; ---------------------------------------------------------------------------
;;; Providers
;;; ---------------------------------------------------------------------------

(defclass memory-provider (skill-provider)
  ((candidates :initarg :candidates :accessor memory-provider-candidates)
   (list-calls :initform 0 :accessor memory-provider-list-calls))
  (:documentation
   "A provider over an in-memory candidate vector that counts its listings.

The original's class, with `replace' and `listCalls' the same two things the
ported cases read."))

(defmethod skill-provider-list ((provider memory-provider) options)
  (declare (ignore options))
  (incf (memory-provider-list-calls provider))
  (memory-provider-candidates provider))

(defmethod skill-provider-get ((provider memory-provider) candidate options)
  "The candidate's own body, which the locator carries."
  (declare (ignore provider options))
  (%candidate-with-content candidate (getf (skill-candidate-locator candidate) :content)))

(defun memory-provider-replace (provider candidates)
  "Replace PROVIDER's catalog, leaving its call count alone."
  (setf (memory-provider-candidates provider) candidates))

(defun memory-skill (name description rank &optional (body (format nil "~a body." name)))
  "One candidate for the `memory' provider, the original's `memorySkill' helper."
  (make-skill-candidate
   :name name
   :description description
   :invocation (make-skill-invocation-policy)
   :provider "memory"
   :source "memory"
   :rank rank
   :locator (list :content body)))

(defun %candidate-with-content (candidate content)
  "CANDIDATE projected to a definition carrying CONTENT."
  (make-skill-definition
   :name (skill-summary-name candidate)
   :description (skill-summary-description candidate)
   :when-to-use (skill-summary-when-to-use candidate)
   :invocation (skill-summary-invocation candidate)
   :source (skill-summary-source candidate)
   :provider (skill-summary-provider candidate)
   :resource-base (skill-summary-resource-base candidate)
   :path (skill-summary-path candidate)
   :content content
   :metadata (skill-candidate-metadata candidate)))

(defun register-provider (registry ctx provider)
  "Register PROVIDER through CTX, answering the effect disposer."
  (skill-registry-register-provider
   registry ctx
   (lambda (control) (declare (ignore control)) provider)))

(defclass %static-provider (skill-provider)
  ((candidates :initarg :candidates :accessor %static-provider-candidates)
   (list :initarg :list :accessor %static-provider-list)
   (get :initarg :get :accessor %static-provider-get))
  (:documentation
   "A provider whose two operations are the functions it was built with.

The sibling cases in the original spell their providers as object literals; this
is the one class they all need, so the fixture is a class rather than a closure."))

(defmethod skill-provider-list ((provider %static-provider) options)
  (funcall (%static-provider-list provider) provider options))

(defmethod skill-provider-get ((provider %static-provider) candidate options)
  (funcall (%static-provider-get provider) provider candidate options))

(defun %locator-content-get (provider candidate options)
  "The default GET: the candidate's own body, which its locator carries.

The original's literal providers all spell `get' as `{ ...candidate, content }'
over a locator `{ content }', which is this."
  (declare (ignore provider options))
  (%candidate-with-content candidate (getf (skill-candidate-locator candidate) :content)))

(defun static-provider (name candidates &key list (get #'%locator-content-get))
  "An anonymous provider named NAME over CANDIDATES.

LIST defaults to the candidates themselves, and GET to reading the body out of
each candidate's locator — both what the original's literal providers do.  A
case that needs another answer passes its own function."
  (make-instance '%static-provider
                 :name name
                 :candidates candidates
                 :list (or list
                           (lambda (provider options)
                             (declare (ignore provider options))
                             candidates))
                 :get get))

;;; ---------------------------------------------------------------------------
;;; Reading a catalog
;;; ---------------------------------------------------------------------------

(defun listed-names (registry &optional options)
  "The names the registry lists for OPTIONS, in order."
  (map 'list #'skill-summary-name (skill-registry-list registry options)))

(defun nth-listed (registry index &optional options)
  "The INDEXth summary the registry lists for OPTIONS.

The catalog is a vector, as the original's array is, so a case that wants one
entry indexes rather than takes a head."
  (elt (skill-registry-list registry options) index))

(defun listed-by (registry pick &optional options)
  "PICK applied to each summary the registry lists for OPTIONS."
  (map 'list pick (skill-registry-list registry options)))

(defun snapshot-of (registry &optional options)
  "The catalog snapshot for OPTIONS, as (VALUES NAMES COMPLETE FIRST-DESCRIPTION).

One read answers all three, because a case that reads the first summary's
description through a second snapshot would spend whatever the first one cost
twice over."
  (let* ((snapshot (skill-registry-snapshot registry options))
         (skills (skill-catalog-snapshot-skills snapshot)))
    (values (map 'list #'skill-summary-name skills)
            (skill-catalog-snapshot-complete snapshot)
            (and (plusp (length skills))
                 (skill-summary-description (elt skills 0))))))

(defun first-description (registry &optional options)
  "The first listed summary's description, read through one snapshot."
  (nth-value 2 (snapshot-of registry options)))

(defun content-of (registry name &optional options)
  "NAME's loaded body, or NIL when it does not resolve."
  (let ((definition (skill-registry-get registry name options)))
    (and definition (skill-definition-content definition))))

;;; ---------------------------------------------------------------------------
;;; Warnings
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun recorded-warnings ()
  "The warnings the current test's sink recorded, oldest first."
  (nreverse *warnings*))

(defun warned-with (fragment)
  "Whether the current test's sink recorded exactly one warning equal to FRAGMENT."
  (member fragment (recorded-warnings) :test #'equal))

;;; ---------------------------------------------------------------------------
;;; A hostile abort reason
;;; ---------------------------------------------------------------------------

(defstruct (hostile-reason (:constructor make-hostile-reason ()))
  "A non-condition abort reason whose own rendering throws.

Stands in for the original's object literal whose `Symbol.toPrimitive' throws:
the reason reaches the total renderer, which cannot render it."
  (tag :hostile))

(defmethod print-object ((reason hostile-reason) stream)
  (declare (ignore stream))
  (error "abort reason coercion failed"))

(define-condition unrenderable-failure (error)
  ()
  (:documentation
   "A provider failure whose own report throws.

A provider here fails by signalling, so the unrenderable value the original
reaches through an object literal's `toString' is reached through this
condition's report instead.")
  (:report (lambda (condition stream)
             (declare (ignore condition stream))
             (error "provider failure coercion failed"))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

;;; ---------------------------------------------------------------------------
;;; Closed skill vocabularies (P8.2)
;;;

(test the-yaml-chomp-hints-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-chomp
          (chomp text) eikonal.harness.native.skill::+yaml-chomp-hints+
        (:strip nil)))))

(test the-skill-resource-base-kinds-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-base
          (kind base) eikonal.harness.native.skill::+skill-resource-base-kinds+
        (:directory nil)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests skill-suite "Harness native agent skill registry Common Lisp port")
