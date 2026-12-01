;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The backend is exercised through real processes on the host, so every case
;;;; that starts one runs a POSIX shell reading a script, and every case that
;;;; spills output points the collector at a scratch directory instead of the
;;;; process's own private one.  Nothing here reaches into the module beyond the
;;;; accessors its own service exports; the two test seams it does reach,
;;;; LOCAL-SUBPROCESS-RUNTIME-INTERNALS and the collector's own internals, are
;;;; the seams the original's specs reach as well.
;;;;
;;;; The backend is a native service: every fixture constructs it with an explicit
;;;; `:INTERNALS' and mounts it through NATIVE-CONTEXT-PLUGIN, whose `:PROVIDE'
;;;; alist puts the instance under
;;;; EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS:+SUBPROCESS-SERVICE-NAME+ — the key a
;;;; consumer resolves.  A fixture reads it back with HOST-SERVICE, the same route
;;;; production code takes, so a case never reaches through a Cordis plugin spec
;;;; or a context config slot.

(in-package #:eikonal.harness.native.subprocess-local/tests)

(def-suite subprocess-local-suite
  :description "The local subprocess backend: executable resolution, the spawn request and its handle, the bounded collector, and the service.")

(in-suite subprocess-local-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------
;;; FiveAM's SIGNALS macro expands to HANDLER-BIND, whose type specifier SBCL
;;; evaluates, so a case that writes a condition name there compiles a variable
;;; reference.  These two helpers take the condition as a value and are the ones
;;; the rest of the checkout already uses.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signaled-condition (thunk)
  "Call THUNK and answer the error it signalled, or NIL when it did not."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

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

(defun realpath (path)
  "PATH's canonical form, the way the original's `realpath' answers it."
  (strip-slashes (namestring (uiop:truename* path))))

(defun join (directory name)
  "DIRECTORY and NAME as one path."
  (concatenate 'string (strip-slashes directory) "/" name))

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-subprocess-test-"))
  "Create an owner-only scratch directory under the temporary directory and
answer its path."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink.

An entry is inspected with LSTAT first, so a symbolic link is unlinked rather than
followed into whatever it names."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone.

A cleanup that cannot finish says so here and now rather than leaving a tree
behind quietly.  The report is a side effect of the handler rather than an entry
pushed onto a list the caller collects, because SBCL deletes that push as
unreachable when the accumulator is a fresh list."
  (handler-case
      (progn (remove-tree path) (not (exists-p path)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun exists-p (path)
  "Whether PATH exists, a broken symlink included."
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun x-ok-p (path)
  "Whether PATH is executable by this process.

The probe is answered here rather than inline in a case because FiveAM's IS is a
macro over HANDLER-BIND, whose type specifier SBCL evaluates; a HANDLER-CASE
written inside IS therefore trips the compiler."
  (handler-case (progn (sb-posix:access path sb-posix:x-ok) t)
    (sb-posix:syscall-error () nil)))

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun write-file (path content &key (mode #o644))
  "Write CONTENT to PATH and set its permission bits to MODE."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create)
    (write-string content stream))
  (sb-posix:chmod path mode)
  path)

(defun read-binary-file (path)
  "PATH's bytes."
  (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8))
    (let ((octets (make-array (max 0 (file-length stream))
                              :element-type '(unsigned-byte 8))))
      (subseq octets 0 (read-sequence octets stream)))))

(defun read-text-file (path)
  "PATH's content as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

;;; ---------------------------------------------------------------------------
;;; Strings and octets
;;; ---------------------------------------------------------------------------

(defun octets (string)
  "STRING as its UTF-8 octets."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun drain-binary-stream (stream)
  "Every octet STREAM yields from its current position to end of file."
  (let ((out (make-array 0 :element-type '(unsigned-byte 8)
                           :adjustable t :fill-pointer 0))
        (buffer (make-array 4096 :element-type '(unsigned-byte 8))))
    (loop for count = (read-sequence buffer stream)
          until (zerop count)
          do (loop for index below count
                   do (vector-push-extend (aref buffer index) out)))
    (coerce out '(simple-array (unsigned-byte 8) (*)))))

(defun stream-text (stream)
  "Every octet STREAM yields, decoded as UTF-8."
  (sb-ext:octets-to-string (drain-binary-stream stream) :external-format :utf-8))

;;; ---------------------------------------------------------------------------
;;; Spawn requests and their output
;;; ---------------------------------------------------------------------------

(defun spec (&key argv cwd (stdin :ignore) (stdout :pipe) (stderr :pipe)
                  control (grace-ms 5000) env signal)
  "One spawn request, spelled the way the seam's vocabulary spells it."
  (list :argv argv
        :cwd (or cwd (strip-slashes (namestring (uiop:temporary-directory))))
        :stdio (list :stdin stdin :stdout stdout :stderr stderr :control control)
        :grace-ms grace-ms
        :env env
        :signal signal))

(defun collect-mode (max-bytes &optional spill-max-bytes)
  "A collect output disposition, with a spill cap when one is asked for."
  (if spill-max-bytes
      (list :max-bytes max-bytes :spill (list :max-bytes spill-max-bytes))
      (list :max-bytes max-bytes)))

(defun sh-path (runtime)
  "The absolute path of the POSIX shell RUNTIME resolves, so a case never
depends on where a bare `sh' would land."
  (subprocess-resolve-executable runtime "sh"))

(defun sh-argv (runtime script)
  "An argv running SCRIPT through RUNTIME's resolved shell."
  (vector (sh-path runtime) "-c" script))

(defun collected-read (handle label &optional (from-byte 0))
  "The reader HANDLE keeps for LABEL, read from FROM-BYTE."
  (let* ((collected (subprocess-handle-collected handle))
         (reader (if (eq label :stdout)
                     (subprocess-collected-stdout collected)
                     (subprocess-collected-stderr collected))))
    (subprocess-output-reader-read-from reader from-byte)))

(defun collected-text (handle label &optional (from-byte 0))
  "The text HANDLE's LABEL reader holds from FROM-BYTE."
  (getf (collected-read handle label from-byte) :text))

(defun wait-until (predicate &key (seconds 10))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

;;; ---------------------------------------------------------------------------
;;; Loading the backend
;;; ---------------------------------------------------------------------------

(defun load-runtime (&key spill-dir)
  "Mount the native local backend on a fresh context and answer (VALUES RUNTIME FIBER).

SPILL-DIR is the runtime's constructor-supplied test seam, so a case that spills
never writes below the process's own private directory.  The service is constructed
first and mounted through the compat adapter with a `:PROVIDE' alist mapping its
native service key to the seam's own `subprocess' key; that mapping is what makes
the instance reachable with HOST-SERVICE, exactly as the source's base class pinned
its service name.  Disposing the fiber stops the native context, and with it the
service's DEACTIVATE."
  (let* ((ctx (cordis:make-context))
         (runtime (make-local-subprocess-runtime :internals (list :spill-dir spill-dir)))
         (fiber (cordis:context-plugin
                 ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list runtime)
                       :provide (list (cons :local-subprocess-runtime
                                            +subprocess-service-name+))))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    (values (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+)
            fiber)))

(defmacro with-runtime ((runtime &key spill-dir) &body body)
  "Run BODY with RUNTIME bound to a freshly loaded backend, disposed afterwards."
  `(multiple-value-bind (,runtime %fiber) (load-runtime :spill-dir ,spill-dir)
     (unwind-protect (progn ,@body)
       (cordis:fiber-dispose %fiber))))

(defun live-handles (runtime)
  "The handles RUNTIME still owns."
  (eikonal.harness.native.subprocess-local::%live-handles runtime))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status.  Every scratch
directory the run created is removed first, including the private spill directory
PRIVATE-SPILL-DIR memoizes."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'subprocess-local-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness local subprocess backend Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness local subprocess backend test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked)))
      (let ((private eikonal.harness.native.subprocess-local::*default-spill-dir*))
        (when private
          (unless (remove-scratch private) (incf leaked))
          (setf eikonal.harness.native.subprocess-local::*default-spill-dir* nil))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
