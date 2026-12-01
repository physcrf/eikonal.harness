;;;; index.lisp --- mount the native settings seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a test mounted by plugin name.  The
;;;; native seam is a plain service the adapter mounts, provided under the same
;;;; consumer-visible key, so a test's `context-get' and protocol calls meet the
;;;; same object the tree gives production code.
;;;;
;;;; The in-memory provider is the shared fixture the migrated consumer suites
;;;; use: one document held by the base class's own cache, with PERSIST recording
;;;; what a write stored.  A suite that needs different behaviour passes its own
;;;; instance to MOUNT-NATIVE-SETTINGS through `:PROVIDER'.

(in-package #:eikonal.harness.test-support.settings-testkit)

(defclass memory-settings-service (settings-service)
  ((document :initarg :document :initform '() :accessor memory-settings-document)
   (writable :initarg :writable :initform t :reader memory-settings-writable)
   (persisted :initform '() :accessor memory-settings-persisted))
  (:default-initargs :name :settings-service :dependencies '())
  (:documentation
   "In-memory settings provider: one document, held by the base class's cache.

DOCUMENT is the raw document the provider loads, already detached by LOAD.
WRITABLE is what SETTINGS-PROVIDER-WRITABLE-P answers.  PERSISTED is every
section PERSIST was called with, oldest first, so a case can read back what a
write stored."))

(defun make-memory-settings (&key context document (writable t))
  "A native in-memory settings provider over DOCUMENT.

CONTEXT is the registration context the service dispatches its events through;
DOCUMENT is the raw namespace-to-section plist."
  (make-instance 'memory-settings-service
                 :context context :document document :writable writable))

(defmethod settings-provider-writable-p ((provider memory-settings-service))
  "Whether the fixture accepts writes, as constructed."
  (memory-settings-writable provider))

(defmethod settings-provider-load ((provider memory-settings-service))
  "The configured document, detached so the caller cannot reach into the cache."
  (detach (memory-settings-document provider)))

(defmethod settings-provider-persist ((provider memory-settings-service) ns section)
  "Record the write; the base class has already cached the section."
  (setf (memory-settings-persisted provider)
        (append (memory-settings-persisted provider)
                (list (list :ns ns :section (detach section)))))
  (values))

(defun memory-settings-sections (provider)
  "The sections PERSIST was called with, oldest first."
  (mapcar (lambda (entry) (getf entry :section))
          (memory-settings-persisted provider)))

(defun push-external (provider document)
  "Simulate an external storage change reaching PROVIDER."
  (settings-publish provider (detach document)))

(defun mount-native-settings (ctx &key document (writable t writable-p) provider)
  "Mount the native settings seam over CTX and answer (VALUES SETTINGS FIBER).

DOCUMENT and WRITABLE seed the shared in-memory provider; WRITABLE defaults to
true and only an explicit NIL constructs a read-only fixture.  PROVIDER mounts a
caller-supplied native instance instead, which is how a suite with its own
provider keeps its own behaviour.  The instance is provided under
EIKONAL.HARNESS.NATIVE.SETTINGS:SETTINGS — the legacy symbol both the adapter's
mapping and every consumer import name — so a test's `context-get' and protocol
calls meet the same object the tree gives production code.  A test that
previously mounted a `settings-file' or memory `settings' plugin calls this
instead."
  (let ((service (or provider
                     (make-memory-settings :context ctx
                                           :document document
                                           :writable (if writable-p writable t)))))
    (values service
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list service)
                   :provide (list (cons :settings-service
                                        'eikonal.harness.native.settings:settings)))))))
