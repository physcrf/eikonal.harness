;;;; memory.lisp --- the in-memory provider fixture and the suite's schemas
;;;;
;;;; Port of `tests/memory.ts`: the smallest real subclass of the service
;;;; definition, used by the seam's own suite in place of a file- or
;;;; network-backed provider.  The provider itself lives in the shared
;;;; EIKONAL.HARNESS.TEST-SUPPORT.SETTINGS-TESTKIT, because every migrated
;;;; consumer suite needs the same fixture; this file keeps the schemas and the
;;;; thin names the seam's own cases were written against.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The document cache is the storage
;;;;     The original keeps its own `doc` beside the base class's document cache
;;;;     and writes both.  The testkit's provider seeds the base's cache from its
;;;;     constructor, `load` reads it, `persist` records the write, and
;;;;     PUSH-EXTERNAL replaces it wholesale.  The observable behaviour is the
;;;;     same, and there is one place a section can be instead of two.
;;;;
;;;;   The configuration is the constructor argument
;;;;     A Common Lisp provider is constructed by its composition, so the seed
;;;;     document and the write policy arrive there; the suite's BOOT reads its
;;;;     own option plist into those arguments.

(in-package #:eikonal.harness.native.settings/tests)

(defun push-external (provider document)
  "Simulate an external storage change reaching the provider."
  (eikonal.harness.test-support.settings-testkit:push-external provider document))

(defun persisted-sections (provider)
  "The sections PERSIST was called with, oldest first."
  (eikonal.harness.test-support.settings-testkit:memory-settings-sections provider))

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
