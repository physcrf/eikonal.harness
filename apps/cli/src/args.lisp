;;;; args.lisp --- the launcher's own argument parsing
;;;;
;;;; Port of `packages/apps/cli/src/args.ts': which profile to boot, which overlays to
;;;; apply, the config dumps, and the `plugin' forwarder.
;;;;
;;;; Differences from the original:
;;;;   A hand-written parser
;;;;     The original uses Commander, whose behaviours (pass-through, positional
;;;;     options, help suppression) exist to hand everything after the launcher's flags to
;;;;     the booted app.  This parser states that rule directly: the launcher's own flags
;;;;     come first and end at the first token it does not know.
;;;;   An invocation is a plist
;;;;     `(:mode :profile|:dump-config|:dump-config-schema|:plugin …)'.  A usage error is a
;;;;     condition carrying the exact `error: …' text the CLI prints.
;;;;   Help and version are not exits
;;;;     Commander exits inside the parser; here `:help' and `:version' are modes, so a
;;;;     caller decides how to print and what status to answer.

(in-package #:eikonal.harness.apps.cli)

(define-condition cli-usage-error (error)
  ((message-text :initarg :message-text :reader cli-usage-error-message))
  (:report (lambda (condition stream)
             (write-string (cli-usage-error-message condition) stream))))

(defun %usage-error (format-control &rest arguments)
  (error 'cli-usage-error :message-text (apply #'format nil format-control arguments)))

(defun %flag-value (argv index)
  "The value of the flag at INDEX, which must have one."
  (let ((value (and (< (1+ index) (length argv)) (aref argv (1+ index)))))
    (when (null value)
      (%usage-error "error: ~a needs a value" (aref argv index)))
    value))

(defun %flag-p (argument)
  (and (plusp (length argument)) (char= (char argument 0) #\-)))

(defun parse-dsh-args (argv version &key manage-desktop-profile)
  "ARGV resolved into one invocation, or a usage error.

The launcher's flags are read from the front; the first token it does not recognise
starts the booted app's own arguments, so `dsh tui --resume abc' hands `--resume abc'
to the tui app and `dsh web -h' prints the web app's help."
  (let ((argv (coerce argv 'vector)))
    (when (zerop (length argv))
      (%usage-error "error: --profile <name> is required"))
    (let ((first (aref argv 0)))
      (cond
        ((equal first "plugin")
         (%parse-plugin argv manage-desktop-profile))
        ((and (not (%flag-p first)) (not (member first '("-h" "--help" "-V" "--version")
                                                  :test #'equal)))
         ;; `dsh <name>' abbreviates `dsh --profile <name>'.
         (%parse-boot (concatenate 'vector (vector "--profile" first) (subseq argv 1))
                      version manage-desktop-profile))
        (t (%parse-boot argv version manage-desktop-profile))))))

(defun %parse-boot (argv version manage-desktop-profile)
  "The boot or dump invocation ARGV names."
  (let ((profile nil) (from-default nil) (patches '()) (dumps '())
        (inner '()) (index 0) (still-flags t))
    (loop while (< index (length argv))
          do (let ((argument (aref argv index)))
               (cond
                 ((not still-flags) (push argument inner))
                 ;; The launcher's help and version act only before a profile is named;
                 ;; after that the flags are the booted app's own.
                 ((and (null profile) (member argument '("-h" "--help") :test #'equal))
                  (return-from %parse-boot (list :mode :help)))
                 ((and (null profile) (member argument '("-V" "--version") :test #'equal))
                  (return-from %parse-boot (list :mode :version :version version)))
                 ((equal argument "--profile")
                  (when profile (%usage-error "error: select a profile only once"))
                  (setf profile (%flag-value argv index))
                  (incf index))
                 ((equal argument "--from-default-profile")
                  (setf from-default (%flag-value argv index))
                  (incf index))
                 ((equal argument "--patch")
                  (push (%flag-value argv index) patches)
                  (incf index))
                 ((equal argument "--dump-config") (push :dump-config dumps))
                 ((equal argument "--dump-default-config") (push :dump-default dumps))
                 ((equal argument "--dump-config-schema") (push :dump-config-schema dumps))
                 ((%flag-p argument)
                  ;; An unknown launcher flag ends the launcher's own flags.
                  (setf still-flags nil)
                  (push argument inner))
                 (t (setf still-flags nil)
                    (push argument inner))))
               (incf index))
    (setf patches (nreverse patches) inner (nreverse inner))
    (unless profile
      (%usage-error "error: --profile <name> is required"))
    (when (equal profile "")
      (%usage-error "error: --profile needs a name"))
    (unless manage-desktop-profile
      (when (equal (string-downcase profile) "desktop")
        (%usage-error "error: profile \"desktop\" is managed exclusively by the Electron application")))
    (when (member "" patches :test #'equal)
      (%usage-error "error: --patch needs a path"))
    (when (and from-default (equal from-default ""))
      (%usage-error "error: --from-default-profile needs a name"))
    (cond
      ((null dumps)
       (append (list :mode :profile :profile profile :patches patches :args inner)
               (when from-default (list :from-default-profile from-default))))
      ((> (length dumps) 1)
       (%usage-error "error: --dump-config, --dump-default-config, and --dump-config-schema are mutually exclusive"))
      ((consp inner)
       (%usage-error "error: config dumps take no app arguments, got ~{~a~^ ~}"
                     (loop for argument in inner
                           collect (format nil "\"~a\"" argument))))
      ((eq (first dumps) :dump-config-schema)
       (append (list :mode :dump-config-schema :profile profile :patches patches)
               (when from-default (list :from-default-profile from-default))))
      (t
       (let ((default-only (eq (first dumps) :dump-default)))
         (when (and default-only patches)
           (%usage-error "error: --dump-default-config prints the bundle layers and takes no --patch"))
         (append (list :mode :dump-config :profile profile
                       :default-only default-only :patches patches)
                 (when from-default (list :from-default-profile from-default))))))))

(defun %parse-plugin (argv manage-desktop-profile)
  "The `plugin' forwarder's invocation.

The remaining arguments are pnpm's, verbatim: the forwarder does not interpret them, so
`add`, `remove`, and `why` cannot disagree with pnpm about a package name."
  (let ((profile nil) (inner '()) (index 1) (still-flags t))
    (loop while (< index (length argv))
          do (let ((argument (aref argv index)))
               (cond
                 ((not still-flags) (push argument inner))
                 ((member argument '("-h" "--help") :test #'equal)
                  (return-from %parse-plugin (list :mode :help)))
                 ((equal argument "--profile")
                  (when profile (%usage-error "error: select a profile only once"))
                  (setf profile (%flag-value argv index))
                  (incf index))
                 ((equal argument "--")
                  (setf still-flags nil))
                 ((%flag-p argument)
                  (setf still-flags nil)
                  (push argument inner))
                 (t (setf still-flags nil)
                    (push argument inner))))
               (incf index))
    (unless profile
      (%usage-error "error: --profile <name> is required for plugin"))
    (when (equal profile "")
      (%usage-error "error: --profile needs a name"))
    (unless manage-desktop-profile
      (when (equal (string-downcase profile) "desktop")
        (%usage-error "error: profile \"desktop\" is managed exclusively by the Electron application")))
    (when (null inner)
      (%usage-error "error: plugin needs pnpm arguments to forward (e.g. add <package>)"))
    (list :mode :plugin
          :profile (if (equal (string-downcase profile) "desktop") "desktop" profile)
          :args (nreverse inner))))

;;; Accessors, so a caller reads an invocation without depending on its shape.

(defun eikonal.harness.invocation-mode (invocation) (getf invocation :mode))
(defun eikonal.harness.invocation-profile (invocation) (getf invocation :profile))
(defun eikonal.harness.invocation-patches (invocation) (getf invocation :patches))
(defun eikonal.harness.invocation-args (invocation) (getf invocation :args))
(defun eikonal.harness.invocation-from-default-profile (invocation) (getf invocation :from-default-profile))
(defun eikonal.harness.invocation-default-only (invocation) (getf invocation :default-only))
