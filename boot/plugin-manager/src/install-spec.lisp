;;;; install-spec.lisp --- reading an install spec before a package manager sees it
;;;;
;;;; Port of `packages/boot/plugin-manager/src/install-spec.ts`.  Which of the
;;;; spec forms a package manager accepts, and for a registry name whether it is
;;;; one the registry can accept.  Nothing here runs anything: the answer is a
;;;; shape plus, for the refused case, the sentence a person reads.
;;;;
;;;; The forms are read in the original's order, and the order matters.  A
;;;; `file:` prefix is stripped before absoluteness is judged, a bare `.` or `..`
;;;; is refused as a relative path rather than falling through to the package
;;;; name rules, and a git host is recognized before the general URL test so that
;;;; a hosted repository URL is a git spec rather than an unsupported URL.
;;;;
;;;; The returned record is a property list rather than the original's object,
;;;; with `:KIND` naming which of the four shapes it is:
;;;;
;;;;   (:kind :registry :spec ... :name ... [:range ...])
;;;;   (:kind :path     :spec ... :path ...)
;;;;   (:kind :tarball  :spec ... [:path ...])
;;;;   (:kind :git      :spec ...)
;;;;
;;;; `:SPEC` is always the trimmed input, which is what a diagnostic quotes back.
;;;;
;;;; One difference: JavaScript's `trim` removes the Unicode space characters and
;;;; `STRING-TRIM` here removes the ASCII ones.  A spec whose only space is a
;;;; non-breaking one is refused as a package name rather than trimmed away.

(in-package #:eikonal.harness.boot.plugin-manager)

(define-condition invalid-install-spec-error (error)
  ((spec :initarg :spec :reader invalid-install-spec-error-spec)
   (reason :initarg :reason :reader invalid-install-spec-error-reason))
  (:documentation
   "A spec neither the package manager nor the registry would take.

REASON is why, as one sentence, and SPEC is the spec as typed and trimmed.  Both
are readable, because a surface that shows the refusal localizes it rather than
printing this report.")
  (:report (lambda (condition stream)
             (format stream "plugin-manager: ~a: ~a"
                     (invalid-install-spec-error-reason condition)
                     (invalid-install-spec-error-spec condition)))))

(defparameter +package-name-max-length+ 214
  "Longest package name the registry accepts.")

(defparameter +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  "The characters a spec is trimmed of.

The original trims the Unicode space characters as well; a spec whose only space
is a non-breaking one is refused here as a package name rather than trimmed.")

(defun %refuse (spec reason)
  "Signal an INVALID-INSTALL-SPEC-ERROR for SPEC, saying REASON."
  (error 'invalid-install-spec-error :spec spec :reason reason))

(defun %strip-file-prefix (spec)
  "SPEC without a leading `file:` or `link:`, or SPEC itself when it has neither."
  (if (or (uiop:string-prefix-p "file:" spec) (uiop:string-prefix-p "link:" spec))
      (subseq spec 5)
      spec))

(defun %absolute-p (path)
  "Return T when PATH is absolute, which is `path.isAbsolute` on POSIX."
  (eikonal.harness.util.home-paths:absolute-path-p path))

;;; ---------------------------------------------------------------------------
;;; The patterns, in the order the original tests them
;;; ---------------------------------------------------------------------------

(defparameter +git-shorthand+ (cl-ppcre:create-scanner "^(?:github|gitlab|bitbucket|gist):"
                                                       :case-insensitive-mode t)
  "A git host shorthand, which the package manager resolves through that host.

These five are DEFPARAMETERs rather than DEFCONSTANTs: a compiled scanner is a
fresh object on every load, and a redefined constant is compared by EQL.")

(defparameter +git-url+ (cl-ppcre:create-scanner "^git(?:\\+[a-z]+)?://|^git@[^:]+:"
                                                 :case-insensitive-mode t)
  "A git URL, with or without a transport, or an scp-style host path.")

(defparameter +hosted-repository-url+
  (cl-ppcre:create-scanner "^https?://[^/]+/[^/]+/[^/#]+(?:\\.git)?(?:#.*)?$"
                           :case-insensitive-mode t)
  "A hosted repository URL: a host and at least two path segments, optionally a ref.")

(defparameter +tarball-spec+ (cl-ppcre:create-scanner "\\.(?:tgz|tar\\.gz)(?:#.*)?$"
                                                      :case-insensitive-mode t)
  "A tarball, on disk or over HTTP.")

(defparameter +package-name+
  (cl-ppcre:create-scanner "^(?:@[a-z0-9][a-z0-9._~-]*/)?[a-z0-9][a-z0-9._~-]*$")
  "An npm package name: URL-safe lowercase segments, an optional scope, no leading dot or underscore.")

(defparameter +relative-path+
  (cl-ppcre:create-scanner "^\\.{1,2}(?:[\\\\/]|$)")
  "A leading `.` or `..` that is a path rather than the start of a package name.")

(defun %matches-p (scanner text)
  "Return T when SCANNER matches TEXT at all.

`scan` answers positions rather than a match object, and NIL when the pattern
does not match, which is the test the original spells `regex.test`."
  (not (null (cl-ppcre:scan scanner text))))

;;; ---------------------------------------------------------------------------
;;; Reading a spec
;;; ---------------------------------------------------------------------------

(defun parse-install-spec (raw)
  "Read RAW into the form a package manager would resolve it as.

A path must be absolute: the working directory of whatever serves the request
means nothing to the person typing into a browser, and a relative path resolved
against the profile would point inside it.  Signals INVALID-INSTALL-SPEC-ERROR
for an empty spec, a relative path, a name the registry would refuse, or a URL
that is neither a git host nor a tarball."
  (let ((spec (string-trim +whitespace+ raw)))
    (when (string= spec "")
      (%refuse spec "the package spec must not be empty"))
    (let* ((path (%strip-file-prefix spec))
           (stripped (not (string= path spec))))
      (when (or stripped (%absolute-p path))
        (unless (%absolute-p path)
          (%refuse spec "a local path must be absolute"))
        (return-from parse-install-spec
          (if (%matches-p +tarball-spec+ path)
              (list :kind :tarball :spec spec :path path)
              (list :kind :path :spec spec :path path)))))
    ;; A bare `.`, `..`, `./x` or `../x` is a relative path, and saying so is
    ;; clearer than reporting it as a package name the registry would refuse.
    (when (%matches-p +relative-path+ spec)
      (%refuse spec "a local path must be absolute"))
    (when (and (or (%matches-p +git-shorthand+ spec)
                   (%matches-p +git-url+ spec)
                   (%matches-p +hosted-repository-url+ spec))
               (not (%matches-p +tarball-spec+ spec)))
      (return-from parse-install-spec (list :kind :git :spec spec)))
    (when (cl-ppcre:scan "^https?://" spec)
      (if (%matches-p +tarball-spec+ spec)
          (return-from parse-install-spec (list :kind :tarball :spec spec))
          (%refuse spec "a URL must point at a git repository or a tarball")))
    ;; The separator is the first `@` past position zero, so the `@` that opens a
    ;; scope is not mistaken for one.
    (let* ((at (position #\@ spec :start 1))
           (name (if at (subseq spec 0 at) spec))
           (range (if at (subseq spec (1+ at)) nil)))
      (when (or (> (length name) +package-name-max-length+)
                (not (%matches-p +package-name+ name)))
        (%refuse spec "not a package name the registry accepts"))
      (when (and range (string= range ""))
        (%refuse spec "a version after @ must not be empty"))
      (if range
          (list :kind :registry :spec spec :name name :range range)
          (list :kind :registry :spec spec :name name)))))
