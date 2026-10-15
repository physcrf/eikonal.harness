;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The turn case needs a model, and this batch's point is the socket and the
;;;; tree rather than the model, so the fixture is a scripted adapter: a
;;;; written-down script of stream chunks, one entry consumed per call, every
;;;; call remembered for the case to inspect.  One entry asks for a `bash' tool
;;;; call, the next answers with a final text, and the remembered calls are what
;;;; prove the tool result was fed back into the second request.

(in-package #:dsh.boot.minimal-driver/tests)

(def-suite minimal-driver-suite
  :description "The minimal driver: the tree it mounts, the socket it serves, and the one turn it runs.")

(in-suite minimal-driver-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;; specifier SBCL evaluates, so a case that writes a bare condition name there
;; compiles a variable reference.  These three take the condition as a value and
;; are the ones the rest of the checkout uses.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun wait-until (predicate &key (seconds 10))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

(defun field (object name)
  "NAME's value in the wire object OBJECT."
  (json-object-field object name))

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

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-minimal-driver-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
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
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; A pty, when the host has one
;;; ---------------------------------------------------------------------------

(defun pty-available-p ()
  "Whether this host can open a pty master.

The bash tool spawns a shell on a pty, so a host without `/dev/ptmx` cannot run
the tool part of the turn case.  That is a sandbox condition rather than a port
defect, so the case guards on it rather than failing."
  (handler-case
      (let ((fd (sb-posix:open "/dev/ptmx" sb-posix:o-rdwr)))
        (sb-posix:close fd)
        t)
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; Ambient state the HTTP case depends on
;;; ---------------------------------------------------------------------------

(defmacro with-no-proxy (&body body)
  "Run BODY with the HTTP library's ambient proxy off, for the whole image.

`DEXADOR:*DEFAULT-PROXY*' is snapshotted from `HTTPS_PROXY' or `HTTP_PROXY' when
that library loads, and in a full build it loads after BOOT/APP-BOOT's suite has
written `HTTP_PROXY' into the process environment, so the loopback request for
the fake model would otherwise be handed to a proxy that has nothing to do with
it and the fake model would see no request at all.

The global value is replaced rather than bound because the turn runs on the
driver's own accept thread, and a thread does not inherit the dynamic bindings
of the thread that started it.  This is the case pinning the ambient state it
depends on; the transport itself leaves the choice alone."
  `(let ((saved dexador:*default-proxy*))
     (unwind-protect (progn (setf dexador:*default-proxy* nil) ,@body)
       (setf dexador:*default-proxy* saved))))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defun text-response (text)
  "One scripted reply streaming TEXT, then finishing on its own."
  (let ((chunks (list (list :type :block-start :index 0 :block-type :text))))
    (loop for character across text
          do (setf chunks (append chunks
                                  (list (list :type :text-delta :index 0
                                              :text (string character))))))
    (coerce (append chunks
                    (list (list :type :block-end :index 0
                                :block (list :type :text :text text))
                          (list :type :usage :usage (list :input-tokens 10
                                                          :output-tokens (length text)))
                          (list :type :finish :reason (list :kind :stop))))
            'vector)))

(defun empty-completion-response ()
  "One scripted reply that degenerates to no content, as both shipped adapters report it.

The terminal chunk is an error finish carrying the canonical EMPTY_RESPONSE code,
which is the shape the deepseek adapter emits for a completion with no content and
the shape the default retry policy leads with."
  (coerce (list (list :type :usage :usage (list :input-tokens 0 :output-tokens 0))
                (list :type :finish
                      :reason (list :kind :error
                                    :failure
                                    (list :message "model returned a completed response with no content"
                                          :code +empty-response-code+))))
          'vector))

(defun tool-call-response (call-id name args)
  "One scripted reply calling NAME with ARGS, finishing on a tool call.

ARGS is a plist the tool's own JSON arguments are written from; the arguments
arrive as two deltas so the assembler accumulates them rather than trusting a
single `block-end'."
  (let ((arguments (json-stringify args)))
    (coerce (list (list :type :block-start :index 0 :block-type :tool-call)
                  (list :type :tool-call-delta :index 0
                        :id call-id :name name
                        :arguments-delta (subseq arguments 0 5))
                  (list :type :tool-call-delta :index 0 :id call-id
                        :arguments-delta (subseq arguments 5))
                  (list :type :block-end :index 0
                        :block (list :type :tool-call :id call-id :name name
                                     :arguments arguments))
                  (list :type :usage :usage (list :input-tokens 10 :output-tokens 5))
                  (list :type :finish :reason (list :kind :tool-calls)))
            'vector)))

(defclass mock-adapter (llm-adapter)
  ((script :initarg :script :accessor mock-adapter-script)
   (requests :initform '() :accessor mock-adapter-requests))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served.

Each call shifts the next entry, so the nth model call gets the nth reply and an
exhausted script refuses the call."))

(defmethod adapter-stream ((adapter mock-adapter) options &key on-chunk)
  (push options (mock-adapter-requests adapter))
  (let ((entry (pop (mock-adapter-script adapter))))
    (unless entry
      (error "mock adapter: script exhausted"))
    entry))

(defun served-requests (adapter)
  "The requests ADAPTER served, oldest first."
  (reverse (mock-adapter-requests adapter)))

(defun tool-result-text (request)
  "The concatenated text of every tool-result block REQUEST carries.

A tool result travels as a user-role message holding a `:tool-result' content
block, so it is found by block type rather than by role; the result's own blocks
are nested in that block's content."
  (with-output-to-string (out)
    (loop for message across (getf request :messages)
          do (loop for block across (message-content message)
                   when (eq (content-block-type block) :tool-result)
                     do (loop for inner across (coerce (content-block-content block) 'vector)
                              when (eq (content-block-type inner) :text)
                                do (write-string (content-block-text inner) out))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status.
Every scratch directory the run created is removed first."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'minimal-driver-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness minimal SDK driver Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness minimal SDK driver test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
