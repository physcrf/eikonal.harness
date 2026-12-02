;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `local-spill-store'.  Here
;;;;     LOAD-FIBER constructs LOCAL-SPILL-STORE (or a test subclass) from the
;;;;     row's configuration and the host's warning sink, then mounts it through
;;;;     NATIVE-CONTEXT-PLUGIN with a `:provide' alist mapping its native service
;;;;     name to `eikonal.harness.native.spill:spill-store'.  That mapping is what
;;;;     makes the store reachable under the seam's key, exactly as the legacy
;;;;     base class's pinned service name did, and disposing the fiber withdraws
;;;;     it.  LOAD-STORE resolves the instance with HOST-SERVICE, the read a
;;;;     consumer performs.
;;;;
;;;;   The two test seams stay generic functions
;;;;     The original's specs subclass LocalSpillStore and override the protected
;;;;     GATHER-ROOTS and DEFAULT-ROOTS-BASE.  The native class can be subclassed
;;;;     freely, and the same two generic methods are written on SWEPT-STORE and
;;;;     DISCOVERING-STORE; a subclass passes an explicit `:NAME' so the native
;;;;     context registers it under its own key.
;;;;
;;;;   The context logger is the host's warning sink
;;;;     The source's logger case installed a Cordis exporter to observe a WARN
;;;;     message.  The native service takes the sink as a constructor argument, so
;;;;     the case hands it CAPTURING-WARN and reads the same message the logger
;;;;     would have printed.

(in-package #:eikonal.harness.native.spill-local/tests)

(def-suite spill-local-suite
  :description "The local spill backend: naming, the write, and the startup sweep.")

(in-suite spill-local-suite)

(defparameter +day+ (* 24 60 60)
  "Seconds in one day; the original's specs count DAY_MS.")

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun join (directory name)
  "DIRECTORY and NAME as one path."
  (concatenate 'string (strip-slashes directory) "/" name))

(defun realpath (path)
  "PATH's canonical form, the way the original's `realpath` answers it."
  (strip-slashes (namestring (uiop:truename* path))))

(defun leaf (path)
  "PATH's last segment."
  (let* ((trimmed (strip-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (if slash (subseq trimmed (1+ slash)) trimmed)))

(defun parent (path)
  "PATH without its last segment."
  (let* ((trimmed (strip-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (if (and slash (plusp slash)) (strip-slashes (subseq trimmed 0 slash)) "/")))

(defun %suffix ()
  "Six alphanumeric characters, the length a private root's suffix has."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-directory (path)
  "Create PATH and every missing parent of it, each owner-only."
  (let ((prefix ""))
    (dolist (part (uiop:split-string path :separator "/"))
      (unless (string= part "")
        (setf prefix (concatenate 'string prefix "/" part))
        (handler-case (sb-posix:mkdir prefix #o700)
          (sb-posix:syscall-error (condition)
            (unless (is-errno condition sb-posix:eexist)
              (error condition)))))))
  path)

(defun make-scratch-dir (&optional (prefix "dsh-spill-test-") parent)
  "Create an owner-only scratch directory under the temporary directory, or under
PARENT, and answer its path.

The default PREFIX deliberately does not have the shape PRIVATE-ROOT creates, so a
fixture is never taken for a prior default root; pass +DEFAULT-ROOT-PREFIX+ for a
fixture that should be discovered."
  (loop with base = (strip-slashes (or parent (namestring (uiop:temporary-directory))))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink.

A scratch tree holds symlinks pointing at other scratch trees, and following one
would delete the target, so every entry is inspected with LSTAT first.

The children are listed with DIRECTORY-ENTRY-NAMES, which is `readdir'.  Neither
mode of SBCL's DIRECTORY can stand in for it here: with `:resolve-symlinks' a
symbolic link is replaced by its target, so a link pointing outside the scratch
tree would hand the removal something it must not delete, and without it every
entry SBCL cannot stat is dropped — which is exactly the dangling link the sweep
case leaves behind."
  (let ((stats (handler-case (sb-posix:lstat path)
                 (sb-posix:syscall-error () nil))))
    (when stats
      (let ((mode (sb-posix:stat-mode stats)))
        (cond ((sb-posix:s-islnk mode) (sb-posix:unlink path))
              ((sb-posix:s-isdir mode)
               (dolist (name (directory-entry-names path))
                 (remove-tree (join path name)))
               (sb-posix:rmdir path))
              (t (sb-posix:unlink path))))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone.

A cleanup that cannot finish says so here and now rather than leaving a tree
behind quietly: this fixture used to leak one tree per run, and the `ignore-errors'
that covered it made the run look the same either way.

The report is a side effect of the handler rather than an entry pushed onto a list
the caller collects, because SBCL deletes that push as unreachable — the
accumulator is a fresh list, and the deletion takes the caller's whole reporting
branch with it, note and all."
  (handler-case (progn (remove-tree path) t)
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun exists-p (path)
  "Whether PATH exists, counted the way the original's `existsSync` counts it.

A broken symlink counts, which is why this is an LSTAT rather than a probe."
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun read-file (path)
  "PATH's content, read as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

(defun write-file (path content)
  "Write CONTENT to PATH with the process's default permissions."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create)
    (write-string content stream))
  path)

(defun touch-aged (path age-days)
  "Set PATH's mtime AGE-DAYS in the past."
  (let ((when (- (unix-now) (round (* age-days +day+)))))
    (sb-posix:utimes path when when))
  path)

(defun write-aged (path content age-days)
  "Write CONTENT to PATH and set its mtime AGE-DAYS in the past."
  (write-file path content)
  (touch-aged path age-days))

(defun hex-leaf-p (leaf)
  "Whether LEAF has the shape SESSION-DIR mints: `session-` plus twelve hex digits."
  (and (= (length leaf) 20)
       (string= "session-" leaf :end2 8)
       (loop for index from 8 below 20
             always (find (char leaf index) "0123456789abcdef"))))

(defun hex-prefixed-p (leaf suffix)
  "Whether LEAF is twelve lowercase hex digits, a dash, then SUFFIX."
  (and (= (length leaf) (+ 13 (length suffix)))
       (loop for index from 0 below 12
             always (find (char leaf index) "0123456789abcdef"))
       (char= (char leaf 12) #\-)
       (string= suffix leaf :start2 13)))

(defun request (&key (session-id "sess-1") (suggested-name "web_fetch.txt")
                     (content "the full body"))
  "A save request, spelled the way the original's helper spells it."
  (list :owner (list :session-id session-id)
        :source (list :kind :tool :tool-name "web_fetch" :call-id "call-1"
                      :label "result")
        :suggested-name suggested-name
        :content content))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun capturing-warn (control &rest arguments)
  "Record the message CONTROL and ARGUMENTS describe, the way a logger would.

The sweep's own sink calls this with one rendered string; the service calls it
with a format control and the message as its argument, so a path holding a tilde
is never read as format syntax.  One or the other, never both."
  (push (if arguments
            (apply #'format nil control arguments)
            (princ-to-string control))
        *warnings*)
  nil)

(defun quiet-warn (control &rest arguments)
  "A sink that discards the message CONTROL and ARGUMENTS describe."
  (declare (ignore control arguments))
  nil)

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Test backends
;;; ---------------------------------------------------------------------------

(defvar *sweep-roots* nil
  "What a swept-store answers for the roots its startup sweep covers.")

(defclass swept-store (local-spill-store)
  ()
  (:documentation
   "A backend whose startup sweep covers exactly *SWEEP-ROOTS*.

The native class is a plain CLOS object, so a subclass is the direct counterpart
of the original's test subclass; the GATHER-ROOTS seam is still a method, which
is also the only way to reach it when the class is instantiated through a row."))

(defmethod local-spill-store-gather-roots ((store swept-store) warn)
  (declare (ignore store warn))
  *sweep-roots*)

(defvar *default-roots-base* nil
  "What a discovering-store answers for the directory it scans for default roots.")

(defclass discovering-store (local-spill-store)
  ()
  (:documentation
   "A backend that discovers prior default roots below *DEFAULT-ROOTS-BASE*.

Its GATHER-ROOTS is the production one, so this is the seam that exercises
discovery without scanning the real temporary directory."))

(defmethod local-spill-store-default-roots-base ((store discovering-store))
  (declare (ignore store))
  *default-roots-base*)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun native-store-key (plugin)
  "The native service key PLUGIN registers under.

The compatible adapter derives the key from the class name, so a plain class
symbol becomes the keyword of the same name; passing it explicitly keeps a test
subclass from inheriting the parent's key."
  (intern (symbol-name plugin) :keyword))

(defun config-for (root cleanup-period-days)
  "The service configuration a load passes.

A NIL ROOT leaves the key out, which is how the service's private-root fallback is
reached, and a CLEANUP-PERIOD-DAYS of :ABSENT leaves its key out too, which is how
a test reaches the schema's own default."
  (let ((config '()))
    (when root (setf config (list* :root root config)))
    (unless (eq cleanup-period-days :absent)
      (setf config (list* :cleanup-period-days cleanup-period-days config)))
    config))

(defun load-fiber (root &key cleanup-period-days (plugin 'local-spill-store)
                            roots base ctx (warn #'quiet-warn))
  "Mount PLUGIN and answer (VALUES CTX FIBER), without reading the service.

A rejected configuration or a failing service body leaves the fiber in the
:FAILED state rather than signalling, so this is what a test uses when it expects
a load to go wrong.  ROOTS and BASE are what a swept-store's gather-roots and a
discovering-store's default-roots-base answer; BASE defaults to an empty scratch
directory, so a discovering-store never scans the real temporary directory.

The mount's `:provide' alist publishes the instance under the spill seam's exact
symbol, which is the registration the legacy base class performed by pinning its
service name."
  (let ((*sweep-roots* roots)
        (*default-roots-base* (or base (make-scratch-dir)))
        (key (native-store-key plugin)))
    (let* ((ctx (or ctx (cordis:make-context)))
           (store (make-instance plugin
                                 :name key
                                 :configuration (config-for root cleanup-period-days)
                                 :warn warn)))
      (values ctx
              (cordis:context-plugin
               ctx 'eikonal.harness.native.compat:native-context-plugin
               (list :services (list store)
                     :provide (list (cons key
                                          'eikonal.harness.native.spill:spill-store))))))))

(defun load-store (root &key cleanup-period-days (plugin 'local-spill-store)
                            roots base ctx (warn #'quiet-warn))
  "Mount PLUGIN and answer (VALUES CTX STORE FIBER).

STORE is resolved through the seam's service key with HOST-SERVICE, the read a
consumer performs, so a load that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx fiber)
      (load-fiber root :cleanup-period-days cleanup-period-days :plugin plugin
                       :roots roots :base base :ctx ctx :warn warn)
    (values ctx
            (eikonal.harness.native.compat:host-service
             ctx 'eikonal.harness.native.spill:spill-store)
            fiber)))

(defun run-sweep (root roots &optional (cleanup-period-days 30))
  "Sweep ROOTS through the service-owned startup sweep.

Disposal follows the load, the way the original's helper disposes the fiber.  The
port's sweep has already finished by then, so what a test reads after this call is
what the original reads after `await fiber.dispose()`."
  (multiple-value-bind (ctx fiber) (load-fiber root :plugin 'swept-store
                                                   :cleanup-period-days cleanup-period-days
                                                   :roots roots)
    (declare (ignore ctx))
    (cordis:fiber-dispose fiber))
  (values))

(defun run-discovering-sweep (root base &optional (cleanup-period-days 30))
  "Sweep ROOT and every prior default root below BASE, through the production
gather-roots."
  (multiple-value-bind (ctx fiber)
      (load-fiber root :plugin 'discovering-store
                       :cleanup-period-days cleanup-period-days :base base)
    (declare (ignore ctx))
    (cordis:fiber-dispose fiber))
  (values))

(defun active (path)
  "PATH as a non-pruned sweep target, the common single-root case."
  (make-sweep-root path nil))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status.  Every scratch
directory the run created is removed first, including the private root
PRIVATE-ROOT memoizes.

A scratch tree the cleanup cannot remove is reported by the removal and, when the
suite itself passed, signalled too: this fixture used to leak one such tree per run
and the `ignore-errors' that covered it made the run look the same either way."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let* ((results (run 'spill-local-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness local spill backend Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness local spill backend test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked)))
      (let ((private eikonal.harness.native.spill-local::*private-root*))
        (when private
          (unless (remove-scratch private) (incf leaked))
          (setf eikonal.harness.native.spill-local::*private-root* nil))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
