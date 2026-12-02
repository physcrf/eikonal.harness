;;;; options.lisp --- the image's command line and its configuration file
;;;;
;;;; An image is a process, so it needs the one thing a library does not: a
;;;; stable spelling of its arguments.  The rules here are the same ones the
;;;; profile drivers apply to their own start options — a stated option wins over
;;;; the environment, an unknown option is refused rather than ignored, and the
;;;; configuration file is read as data, never loaded.
;;;;
;;;; The file is a single plist:
;;;;
;;;;   (:workspace "/home/crf/work"
;;;;    :home "/home/crf/.dsh"
;;;;    :permission-mode "workspace-write")
;;;;
;;;; It is read with `*read-eval*' off, so a `#.' form is a refusal rather than
;;;; startup code, and every key is checked against +CONFIG-FILE-KEYS+.  A typo
;;;; therefore fails at startup, where the operator can see it, instead of
;;;; mounting a tree with a default the operator did not choose.

(in-package #:eikonal.harness.boot.delivery)

(defparameter +config-file-keys+
  '(:workspace :home :permission-mode :provider :model :api-key-env :base-url
    :persona-prefix :extra-roots :config-overrides)
  "The keys a configuration file may state.

These are exactly the keys EIKONAL.HARNESS.BOOT.STANDARD-DRIVER:RESOLVE-CONFIG
reads, so the file cannot promise a setting the driver ignores.  `:extra-roots'
and `:config-overrides' take lists, as the driver documents.")

(defparameter +usage+
  "eikonal-harness --- mount the standard driver tree from a saved image.

Usage:
  eikonal-harness [options]

Options:
  --config PATH           read the start options from PATH (a Lisp plist file)
  --workspace DIR         the workspace root (default: the current directory)
  --home DIR              the harness home (default: $DSH_HOME or ~/.dsh)
  --permission-mode MODE  read-only | workspace-write | danger-full-access
  --provider NAME         the model provider route (default: deepseek-official)
  --model NAME            the model name (default: deepseek-flash)
  --api-key-env NAME      the environment variable holding the API key
  --base-url URL          the provider endpoint (default: $DEEPSEEK_BASE_URL)
  --extra-root DIR        an absolute directory writable besides the workspace
                          (repeatable; replaces the configuration file's list)
  --print-config          print the resolved configuration before booting
  --debug                 debug policy: failures enter the debugger (dev image)
  --prod                  production policy: failures print and exit non-zero
  --hold                  stay alive after a successful boot (dev images do by
                          default; --once asks a dev image to exit)
  --once                  exit after reporting, even on a dev image
  --slynk                 start a Slynk server on 4005 (dev image)
  --slynk-port PORT       start a Slynk server on PORT (dev image)
  --no-slynk              do not start the image's own Slynk server; an enabled
                          P4 debug policy (DSH_DEBUG) may still start one
  --version               print the image kind and build version, then exit
  -h, --help              print this help, then exit

The configuration file is one plist and is never evaluated:

  (:workspace \"/home/crf/work\"
   :home \"/home/crf/.dsh\"
   :permission-mode \"workspace-write\"
   :extra-roots (\"/home/crf/.quicklisp/local-projects\"))

Command-line options override the configuration file; the file overrides the
environment.  Exit status: 0 every row activated; 1 a row did not activate or
boot failed; 2 a usage or configuration-file error.
")

(defun %option-present-p (options key)
  "Whether KEY is a member of the OPTIONS plist, even with a NIL value."
  (loop for (candidate nil) on options by #'cddr
        thereis (eq candidate key)))

(defun %option-value (rest flag)
  "Pop REST's value for FLAG, refusing an absent or empty one."
  (let ((value (pop rest)))
    (when (or (null value) (zerop (length value)))
      (error "~a needs a value" flag))
    (values value rest)))

(defun %parse-slynk-port (text)
  "TEXT as a TCP port number."
  (let ((port (handler-case (parse-integer text :junk-allowed nil)
                (error () nil))))
    (unless (and port (<= 1 port 65535))
      (error "--slynk-port needs a port between 1 and 65535; got ~s" text))
    port))

(defun parse-options (argv)
  "ARGV as the image's option plist.

The answer keeps the driver's start options (`:WORKSPACE', `:HOME',
`:PERMISSION-MODE', ...) beside the image's own (`:CONFIG', `:HELP', `:HOLD',
`:DEBUG', `:SLYNK-PORT', ...), so CONFIG-OPTIONS has one list to read.  An
unknown flag is a refusal: a misspelled option must not silently mount a
differently configured tree."
  (loop with options = '()
        with rest = (copy-list argv)
        while rest
        for flag = (pop rest)
        do (cond
             ((member flag '("-h" "--help") :test #'string=)
              (setf (getf options :help) t))
             ((string= flag "--version")
              (setf (getf options :version) t))
             ((string= flag "--config")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :config) value)))
             ((string= flag "--workspace")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :workspace) value)))
             ((string= flag "--home")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :home) value)))
             ((string= flag "--permission-mode")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :permission-mode) value)))
             ((string= flag "--provider")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :provider) value)))
             ((string= flag "--model")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :model) value)))
             ((string= flag "--api-key-env")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :api-key-env) value)))
             ((string= flag "--base-url")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest* (getf options :base-url) value)))
             ((string= flag "--extra-root")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest*)
                (push value (getf options :extra-roots))))
             ((string= flag "--print-config")
              (setf (getf options :print-config) t))
             ((string= flag "--debug")
              (setf (getf options :debug) t))
             ((string= flag "--prod")
              (setf (getf options :prod) t))
             ((string= flag "--hold")
              (setf (getf options :hold) t))
             ((string= flag "--once")
              (setf (getf options :once) t))
             ((string= flag "--slynk")
              (setf (getf options :slynk-port)
                    (or (getf options :slynk-port) 4005)))
             ((string= flag "--slynk-port")
              (multiple-value-bind (value rest*) (%option-value rest flag)
                (setf rest rest*
                      (getf options :slynk-port) (%parse-slynk-port value))))
             ((string= flag "--no-slynk")
              (setf (getf options :no-slynk) t))
             (t (error "unknown option ~s; try --help" flag)))
        finally
           (when (and (getf options :debug) (getf options :prod))
             (error "--debug and --prod are mutually exclusive"))
           (when (and (getf options :hold) (getf options :once))
             (error "--hold and --once are mutually exclusive"))
           (when (getf options :extra-roots)
             (setf (getf options :extra-roots)
                   (nreverse (getf options :extra-roots))))
           (return options)))

(defun %validate-config-plist (form path)
  "FORM as a configuration plist read from PATH, or a refusal."
  (unless (listp form)
    (error "configuration file ~a must hold one plist; got ~s" path form))
  (loop for tail on form by #'cddr
        for key = (first tail)
        do (unless (cdr tail)
             (error "configuration file ~a has an odd number of members" path))
           (unless (keywordp key)
             (error "configuration file ~a has a non-keyword key ~s" path key))
           (unless (member key +config-file-keys+)
             (error "configuration file ~a states unknown key ~s; allowed: ~s"
                    path key +config-file-keys+)))
  form)

(defun read-config-file (path)
  "Read PATH as the one configuration plist it must hold.

The file is read, never loaded: `*read-eval*' is off, the reading package is this
module's, and a second form is a refusal rather than a silent truncation.  The
value is validated for shape and key names here; value types are checked by the
driver's RESOLVE-CONFIG when they are actually used."
  (unless (uiop:file-exists-p path)
    (error "configuration file ~a does not exist" path))
  (with-open-file (in path :direction :input :external-format :utf-8)
    (let ((*read-eval* nil)
          (*package* (find-package '#:eikonal.harness.boot.delivery)))
      (let ((form (read in nil :eof)))
        (when (eq form :eof)
          (error "configuration file ~a holds no form" path))
        (unless (eq (read in nil :eof) :eof)
          (error "configuration file ~a holds more than one form" path))
        (%validate-config-plist form path)))))

(defun config-options (options)
  "The start-option plist the driver's RESOLVE-CONFIG takes.

OPTIONS is PARSE-OPTIONS' answer.  The configuration file is read when stated,
and the command line is placed first, because RESOLVE-CONFIG reads the first
occurrence of a key: the command line wins, the file fills the rest, and the
environment supplies whatever neither states."
  (let* ((file (and (getf options :config)
                    (read-config-file (getf options :config))))
         (command-line
           (loop for key in '(:workspace :home :permission-mode :provider :model
                              :api-key-env :base-url :persona-prefix :extra-roots)
                 when (%option-present-p options key)
                   append (list key (getf options key)))))
    (append command-line file)))
