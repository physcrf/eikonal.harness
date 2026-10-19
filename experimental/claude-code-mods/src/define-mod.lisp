;;;; define-mod.lisp --- wrapping a Claude Code mod as a plugin
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/define-mod.ts':
;;;; `defineMod' turns a mod's `register(on, options)' into a DSH plugin whose
;;;; mount registers the mod with the bridge service, and whose unmount removes the
;;;; mod's hooks, timers, and registrations.
;;;;
;;;; Differences from the original:
;;;;;
;;;;   The plugin is a structure carrying an APPLY function
;;;;     `ModPlugin' is an object with `name', `inject', `Config', `definition', and
;;;;     `apply'; a Lisp plugin is either a DEFPLUGIN form or a callable, so a
;;;;     structure with an APPLY function fills the same role for a dynamically
;;;;     defined mod.
;;;;   The options are a plist, and the overlay is a plist merge
;;;;     `PluginOptions' is a record of scalar or string-array values; here it is a
;;;;     string-keyed plist.  `{ ...userConfig, ...config }' is the deployment
;;;;     configuration replacing the user's default per key.
;;;;   The service is reached through a generic
;;;;     `ctx.claudeCodeMods.add(definition)' is CLAUDE-CODE-MODS-ADD, so this
;;;;     module does not decide where the bridge service lives.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +claude-code-mods-service-name+ "claudeCodeMods"
  "The bridge service a mod registers with.

A string, because the original names the service `claudeCodeMods' in its inject
list and Cordis accepts either a symbol or a string; the string keeps the wire
name verbatim.")

(defparameter +mod-plugin-inject+ (list +claude-code-mods-service-name+)
  "The services a mod plugin reads: the mods bridge.")

(defun prefixed-mod-plugin-name (name)
  "The plugin name a mod called NAME mounts under."
  (format nil "claude-code-mod-~a" name))

(defun %plugin-name-p (name)
  "Whether NAME is a plugin name Claude Code accepts: letters, digits, `_' and `-'."
  (and (stringp name)
       (plusp (length name))
       (<= (length name) 64)
       (every (lambda (character)
                (or (alphanumericp character)
                    (char= character #\_)
                    (char= character #\-)))
              name)))

(defun mod-option-value-p (value)
  "Whether VALUE is one of `userConfig''s value types: a scalar or a string array."
  (or (stringp value)
      (numberp value)
      (eq value t)
      (eq value :false)
      (and (vectorp value) (every #'stringp (coerce value 'list)))))

(defun %mod-options-p (options)
  (loop for (key value) on options by #'cddr
        always (and (stringp key) (mod-option-value-p value))))

(defstruct (mod-plugin
            (:constructor make-mod-plugin
                (&key (name "") (inject '()) definition apply)))
  "A mod wrapped as a plugin."
  (name "" :read-only t)
  (inject '() :read-only t)
  (definition nil :read-only t)
  (apply nil :read-only t))

(defun mod-definition (spec)
  "The mod definition SPEC describes, as the bridge and the test kit load it.

SPEC is a plist of `:NAME', optional `:VERSION' and `:ROOT', a `:USER-CONFIG'
plist, and the `:REGISTER' function.  Answers a plist in which an absent optional
member is omitted rather than stated empty."
  (let* ((name (getf spec :name))
         (version (getf spec :version))
         (root (getf spec :root))
         (user-config (or (getf spec :user-config) '()))
         (register (getf spec :register)))
    (unless (%plugin-name-p name)
      (error "claude-code-mods: mod name must match [A-Za-z0-9_-]{1,64}: ~s" name))
    (unless (%mod-options-p user-config)
      (error "claude-code-mods: userConfig values must be strings, numbers, booleans, or string arrays"))
    (unless (functionp register)
      (error "claude-code-mods: a mod needs a register function"))
    (append (list :name name :options user-config :register register)
            (when version (list :version version))
            (when root (list :root root)))))

(defun %with-options (definition options)
  "DEFINITION with its `:OPTIONS' member replaced by OPTIONS.

Appending a second `:OPTIONS' pair would leave GETF reading the first one, so the
member is replaced in place."
  (let ((copy (copy-list definition))
        (cell nil))
    (setf cell (member :options copy))
    (if cell
        (setf (cadr cell) options)
        (setf copy (append copy (list :options options))))
    copy))

(defun overlay-mod-options (user-config config)
  "USER-CONFIG overlaid by CONFIG, the deployment's values winning per key."
  (let ((merged (copy-list user-config)))
    (loop for (key value) on config by #'cddr
          do (let ((cell (member key merged :test #'equal)))
               (if cell
                   (setf (cadr cell) value)
                   (setf merged (append merged (list key value))))))
    merged))

(defun define-mod (spec)
  "Wrap SPEC's mod as a plugin.

The plugin's config overlays the mod's `userConfig' and reaches `register' as its
options; mounting it registers the mod with the bridge service, and unmounting
removes it."
  (let* ((user-config (copy-list (or (getf spec :user-config) '())))
         (definition (mod-definition (list* :user-config user-config spec))))
    (make-mod-plugin
     :name (prefixed-mod-plugin-name (getf spec :name))
     :inject +mod-plugin-inject+
     :definition definition
     :apply (lambda (ctx config)
              (claude-code-mods-add
               (cordis:context-get
                (loop for current = ctx then (cordis:context-parent current)
                      while (and current (cordis:context-parent current))
                      finally (return current))
                +claude-code-mods-service-name+)
               (%with-options definition
                              (overlay-mod-options user-config config)))))))

(defgeneric claude-code-mods-add (service definition)
  (:documentation
   "Add DEFINITION to the mods bridge SERVICE and answer its disposer.

Answers a function that removes the mod's hooks, timers, and registrations.")
  (:method ((service t) definition)
    (declare (ignore definition))
    (error "claude-code-mods: the bridge service does not implement add()")))
