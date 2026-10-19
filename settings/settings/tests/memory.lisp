;;;; memory.lisp --- the in-memory provider fixture
;;;;
;;;; Port of `tests/memory.ts`: the smallest real subclass of the service
;;;; definition, used by the seam's own suite in place of a file- or
;;;; network-backed provider.  It lives in tests/ because production providers
;;;; live in their own packages.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The document cache is the storage
;;;;     The original keeps its own `doc` beside the base class's document cache
;;;;     and writes both.  Here the base's cache is the storage: `load` reads the
;;;;     configured document into it, `persist` records the write, and
;;;;     PUSH-EXTERNAL replaces it wholesale.  The observable behaviour is the
;;;;     same, and there is one place a section can be instead of two.
;;;;
;;;;   The configuration is the constructor argument
;;;;     A Common Lisp service is constructed by the framework from the config its
;;;;     fiber resolved, so the seed document, the writability, and the artificial
;;;;     persist latency all arrive there.

(in-package #:eikonal.harness.settings.settings/tests)

(cordis:defservice memory-settings (settings)
    ((persisted :initform '() :accessor memory-settings-persisted))
  :documentation
  "In-memory settings provider: one document, seeded from the plugin config.

The configuration is a plist whose `:doc` is the raw document, `:writable` states
whether writes are accepted, and `:persist-delay-ms` makes a write slow — which
the original uses to interleave concurrent asynchronous writes and which this port
records but cannot act on, there being nothing to interleave.")

(defun memory-settings-writable-flag (provider)
  "The configured writability, defaulting to true when the key is absent."
  (let ((config (cordis:service-config provider)))
    (if (member :writable config)
        (getf config :writable)
        t)))

(defmethod settings-provider-writable-p ((provider memory-settings))
  (memory-settings-writable-flag provider))

(defmethod settings-provider-load ((provider memory-settings))
  "The configured document, detached so the caller cannot reach into the cache."
  (eikonal.harness.settings.settings::detach (getf (cordis:service-config provider) :doc)))

(defmethod settings-provider-persist ((provider memory-settings) ns section)
  "Record the write; the base class has already cached the section."
  (setf (memory-settings-persisted provider)
        (append (memory-settings-persisted provider)
                (list (list :ns ns :section (eikonal.harness.settings.settings::detach section)))))
  (values))

(defun push-external (provider document)
  "Simulate an external storage change reaching the provider."
  (settings-publish provider (eikonal.harness.settings.settings::detach document)))

(defun persisted-sections (provider)
  "The sections PERSIST was called with, oldest first."
  (mapcar (lambda (entry) (getf entry :section))
          (memory-settings-persisted provider)))

;;; ---------------------------------------------------------------------------
;;; The schemas the suite registers
;;; ---------------------------------------------------------------------------

(defun const-union (&rest values)
  "A schema accepting exactly one of VALUES."
  (schemastery:schema-union (mapcar #'schemastery:schema-const values)))

(defparameter +theme-schema+
  (schemastery:schema-object
   (list :theme (schemastery:schema-default (const-union "dark" "light") "dark")
         :font-size (schemastery:schema-default (schemastery:schema-number) 14)))
  "The flat namespace the suite registers most often.")

(defparameter +nested-schema+
  (schemastery:schema-object
   (list :retry (schemastery:schema-object
                 (list :attempts (schemastery:schema-default (schemastery:schema-number) 2)
                       :delay-ms (schemastery:schema-default (schemastery:schema-number) 100)))
         :tags (schemastery:schema-default
                (schemastery:schema-array (schemastery:schema-string))
                #("default"))))
  "A namespace with a nested object and an array.")

(defparameter +keyed-schema+
  (schemastery:schema-object
   (list :api-key (schemastery:schema-role (schemastery:schema-string) :secret)
         :base-url (schemastery:schema-string)
         :reasoning (schemastery:schema-string)))
  "A namespace with a secret slot, for the redaction and mutate cases.")

(defparameter +revision-schema+
  (schemastery:schema-object
   (list :a (schemastery:schema-default (schemastery:schema-string) "base-a")
         :b (schemastery:schema-string)))
  "A namespace whose first field has a default, for the revision cases.")

(defun theme-config (&optional (doc '()))
  "The provider configuration the flat-namespace cases use."
  (list :doc doc))

(defun keyed-doc (section)
  "A document holding one `keyed` section."
  (list "keyed" section))
