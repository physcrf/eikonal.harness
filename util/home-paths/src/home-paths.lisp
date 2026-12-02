;;;; home-paths.lisp --- where the harness keeps its user data
;;;;
;;;; Port of `packages/util/home-paths/src/index.ts`.  The harness keeps every
;;;; piece of user data under one root, and this file is the only place that
;;;; decides what that root is.
;;;;
;;;; Paths are strings here, not pathnames.  The original works on strings
;;;; throughout, and the callers that consume these values either hand them to a
;;;; configuration expression or compare them for equality; a namestring would
;;;; have to be produced at every one of those seams anyway, and a Common Lisp
;;;; directory pathname prints with a trailing separator the original never has.
;;;;
;;;; Two parts of the original have no counterpart:
;;;;
;;;;   `canonicalizeWatchPath`
;;;;     Gives a native filesystem watcher one canonical spelling of a path
;;;;     through `realpath`, including for a suffix that does not exist yet.  The
;;;;     port has no file watcher -- the upstream include layer states the same, and
;;;;     nothing calls its `refresh` -- so there is nothing to canonicalize for.
;;;;
;;;;   Windows drive letters and UNC paths
;;;;     `path.resolve` and `path.join` carry branches for them.  This port reads
;;;;     POSIX separators only, as it does everywhere else.

(in-package #:eikonal.harness.util.home-paths)

(alexandria:define-constant +dsh-home-dir-name+ ".dsh"
  :test #'equalp
  :documentation "Directory name for the default harness home under the operating-system home.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string; SBCL
compares a redefined constant by EQL and two equal strings never are.")

(alexandria:define-constant +default-dsh-home-display+ "~/.dsh"
  :test #'equalp
  :documentation "Stable user-facing display form for the default harness home.")

(alexandria:define-constant +eikonal.harness.home-env+ "DSH_HOME"
  :test #'equalp
  :documentation "Environment variable that overrides the default harness home.")

;;; ---------------------------------------------------------------------------
;;; The operating-system home
;;; ---------------------------------------------------------------------------

(defun home-directory ()
  "The operating-system home directory, without a trailing separator.

Node's `os.homedir()` reads $HOME on POSIX and the password database otherwise.
USER-HOMEDIR-PATHNAME consults both, and its namestring ends in a separator
where the original's value does not, so it is trimmed here once rather than at
every concatenation."
  (let ((name (namestring (user-homedir-pathname))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun default-dsh-home ()
  "The absolute default harness home path."
  (join-path (home-directory) +dsh-home-dir-name+))

(defun expand-home-path (path)
  "Expand the tilde prefixes PATH may begin with against the operating-system home.

A `~` that names a user (`~other/...`) is left alone, as the original leaves it:
only a bare `~` and the two `~/` spellings are supported."
  (cond ((string= path "~") (home-directory))
        ((or (uiop:string-prefix-p "~/" path) (uiop:string-prefix-p "~\\" path))
         (join-path (home-directory) (subseq path 2)))
        (t path)))

;;; ---------------------------------------------------------------------------
;;; Joining and normalizing
;;; ---------------------------------------------------------------------------

(defun join-path (base &rest segments)
  "BASE with SEGMENTS appended, separated by `/`.

A segment that is empty or only separators contributes nothing, which is what
`path.join` does with one; BASE keeps its own leading separator, which is why
this is not a plain re-join of trimmed pieces."
  (reduce (lambda (accumulated segment)
            (let ((tail (string-trim "/" (string segment))))
              (if (string= tail "")
                  accumulated
                  (format nil "~a/~a" (string-right-trim "/" accumulated) tail))))
          segments :initial-value (string base)))

(defun absolute-path-p (path)
  "Return T when PATH is absolute."
  (and (> (length path) 0) (char= (char path 0) #\/)))

(defun normalize-path (path)
  "PATH made absolute against the working directory, with `.` and `..` resolved.

`path.resolve` does this, and the layering in app boot compares a resolved home
against a resolved working directory, so two spellings of one directory have to
compare equal."
  (let ((absolute (if (absolute-path-p path)
                      path
                      (join-path (namestring (uiop:getcwd)) path))))
    (let ((parts '()))
      (dolist (part (uiop:split-string absolute :separator "/"))
        (cond ((or (string= part "") (string= part ".")) nil)
              ((string= part "..") (when parts (pop parts)))
              (t (push part parts))))
      (format nil "/~{~a~^/~}" (nreverse parts)))))

;;; ---------------------------------------------------------------------------
;;; The harness home
;;; ---------------------------------------------------------------------------

(defun blank-p (text)
  "Return T when TEXT is NIL, empty, or only whitespace."
  (or (null text)
      (string= "" (string-trim '(#\Space #\Tab #\Newline #\Return) text))))

(defun resolve-dsh-home (&optional configured)
  "Resolve the single-root harness home and return it as an absolute string.

Precedence, highest first: an explicit CONFIGURED path, `$DSH_HOME`, then
`~/.dsh`.  A blank `$DSH_HOME` counts as unset, so an empty override never
resolves the home to the working directory."
  (let* ((from-env (uiop:getenv +eikonal.harness.home-env+))
         (selected (or configured
                       (if (blank-p from-env) (default-dsh-home) from-env))))
    (normalize-path (expand-home-path selected))))

(defun eikonal.harness.home-path (&rest segments)
  "Join SEGMENTS onto the resolved harness home; no segments returns the home."
  (apply #'join-path (resolve-dsh-home) segments))

(defun eikonal.harness.cache-path (&optional options-or-segment &rest segments)
  "Join SEGMENTS onto the resolved home's `cache` directory without creating it.

OPTIONS-OR-SEGMENT is either the first path segment, as a string, or a plist
whose `:dsh-home` overrides the home; omitting it uses the default resolution.
The two forms are the original's `string | { dshHome?: string }`."
  (if (stringp options-or-segment)
      (apply #'eikonal.harness.home-path "cache" options-or-segment segments)
      (apply #'join-path
             (resolve-dsh-home (getf options-or-segment :dsh-home))
             "cache" segments)))

(defun eikonal.harness.home-display (resolved-home)
  "Describe RESOLVED-HOME symbolically for a user-facing message.

Never an absolute machine path: the default home is labelled `~/.dsh` and any
other is labelled `$DSH_HOME`, whether or not the variable is what selected it."
  (if (string= resolved-home (normalize-path (default-dsh-home)))
      +default-dsh-home-display+
      (format nil "$~a" +eikonal.harness.home-env+)))
