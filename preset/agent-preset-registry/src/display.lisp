;;;; display.lisp --- display resolution for roster presets
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/display.ts.
;;;;
;;;; Every surface that renders a preset name resolves it the same way: the
;;;; shipped presets carry dictionary copy keys (translated), and metadata a user
;;;; authored is never translated.  The fold is pure, so a browser bundle inlines
;;;; it and the Host shares the one table of which shipped id carries which key.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Copy keys are keywords
;;;;     The dictionary keys `presetStandardName' and friends are keywords here,
;;;;     because this port has no locale dictionary module and a keyword is the
;;;;     identity a translator switches on.
;;;;   The translator is a function
;;;;     `t(key)' is `(FUNCALL TRANSLATOR KEY)'; it answers the active locale's
;;;;     copy for that key.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(alexandria:define-constant +built-in-preset-keys+ '(("standard" . (:preset-standard-name :preset-standard-description))
    ("ptc" . (:preset-ptc-name :preset-ptc-description))
    ("minimal" . (:preset-minimal-name :preset-minimal-description))
    ("cordis" . (:preset-cordis-name :preset-cordis-description)))
  :test #'equalp
  :documentation "The shipped presets and the dictionary keys carrying their copy.

A shipped preset publishes no name; a declaration that names itself owns its
copy, which is why detection also requires an absent name.")

(defun built-in-preset-p (preset)
  "Whether PRESET is one of the shipped presets whose copy the dictionaries carry.

The id must be shipped AND the declaration must publish no name: a preset that
names itself owns its copy even when it reuses a shipped id."
  (and (null (getf preset :name))
       (assoc (getf preset :id) +built-in-preset-keys+ :test #'equal)
       t))

(defun preset-display-text (preset translator)
  "Resolve PRESET's display copy without translating user-authored metadata.

PRESET is a roster row plist.  TRANSLATOR is called as `(FUNCALL TRANSLATOR KEY)'
for a shipped preset's copy keys.  Answers `(:name … [:description …])': the
localized copy for a known shipped preset, otherwise the declaration's own name
(falling back to its id) and description."
  (let ((keys (and (built-in-preset-p preset)
                   (cdr (assoc (getf preset :id) +built-in-preset-keys+
                               :test #'equal)))))
    (if keys
        (list :name (funcall translator (first keys))
              :description (funcall translator (second keys)))
        (append (list :name (or (getf preset :name) (getf preset :id)))
                (when (stringp (getf preset :description))
                  (list :description (getf preset :description)))))))
