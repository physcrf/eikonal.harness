;;;; legacy.lisp --- the one-shot legacy settings import
;;;;
;;;; Port of `LEGACY_SECTION_ENTRIES' and `importLegacyDocument' in
;;;; `packages/settings/settings/src/index.ts': which old section names still exist, and
;;;; the plan one import runs.
;;;;
;;;; Differences from the original:
;;;;   The plan is data
;;;;     The original renames the file and calls `update' per section, logging a warning
;;;;     when one fails.  `LEGACY-IMPORT-PLAN' answers the ordered `(:entry … :values …)'
;;;;     pairs, so a caller can import them one by one and report each failure; the
;;;;     rename is the caller's step, because it must happen before the file is read.
;;;;   The shell section follows the platform
;;;;     `shell' became two entries — `pwsh-sandbox' on Windows, `bash-sandbox'
;;;;     elsewhere — which is a mapping, not a constant.

(in-package #:eikonal.harness.settings.settings)

(alexandria:define-constant +legacy-section-entries+ '(("ui-developer-tools" . "ui-settings")
    ("ui-onboarding" . "ui-settings-general"))
  :test #'equalp
  :documentation "The legacy sections whose entry is not the section name itself.")

(defun legacy-section-entry (section platform)
  "The profile entry SECTION's values belong to on PLATFORM.

Most sections kept their name, so the mapping is the two renamed UI sections plus the
shell, which split by platform when the sandboxes were renamed."
  (cond
    ((assoc section +legacy-section-entries+ :test #'equal)
     (cdr (assoc section +legacy-section-entries+ :test #'equal)))
    ((equal section "shell")
     (if (eq platform :windows) "pwsh-sandbox" "bash-sandbox"))
    (t section)))

(defun legacy-import-plan (sections &key (platform :unix))
  "The import PLAN for the legacy document's SECTIONS.

SECTIONS is an alist `(section . values)' in the document's order; the plan keeps that
order because a later section may rely on an earlier one's entry existing.  An empty
section is still planned: the entry exists, and an empty update is how the import says
so."
  (loop for (section . values) in sections
        collect (list :entry (legacy-section-entry section platform)
                      :values values)))

(defun legacy-import-kept-p (path exists-p)
  "Whether a legacy import at PATH runs, given EXISTS-P.

The file is renamed to `<path>.imported' before it is read, so a crash mid-import leaves
neither a second import nor a lost document."
  (and path (funcall exists-p path) t))

(defun legacy-imported-path (path)
  "Where the legacy document at PATH is kept after one import."
  (concatenate 'string path ".imported"))

(alexandria:define-constant +legacy-document-names+ '("settings.json" "settings.yaml" "settings.yml")
  :test #'equalp
  :documentation "The document names an older deployment may have written, in preference order.

Only the JSON spelling is readable here: this port has no YAML library, so a
`settings.yaml' is reported as unimportable rather than parsed as something it is not.")

(defun legacy-import-outcome (document-present-p names-present)
  "What a one-shot legacy import does, given NAMES-PRESENT in preference order.

The provider's own document wins: an import never overwrites a document this
deployment already manages.  Otherwise the first legacy name present decides, and a YAML
document is reported as unsupported instead of being read as JSON."
  (cond
    (document-present-p (list :imported nil :reason :present))
    ((null names-present) (list :imported nil :reason :absent))
    ((string-equal (pathname-type (first names-present)) "json")
     (list :imported t :name (first names-present)))
    (t (list :imported nil :reason :unsupported :name (first names-present)))))
