;;;; index.lisp --- the shared fixture: five faults and the doubles that inject them
;;;;
;;;; The P4 roadmap asks for provider 500, JSONL corruption, PTY disconnect,
;;;; disk-full, and budget exhaustion.  Each is injected through the protocol the
;;;; production boundary already speaks rather than through a private hook:
;;;;
;;;;   provider 500     an LLM adapter whose STREAM signals LLM-ERROR with
;;;;                    `:status 500'; the service boundary then signals
;;;;                    PROVIDER-REQUEST-FAILED before projecting the failure.
;;;;   JSONL corruption a real backend on a scratch root whose artifact is
;;;;                    edited the way a crash or a bad writer would leave it.
;;;;   disk-full        the JSONL storage protocol's own error path: a storage
;;;;                    double signals `SB-POSIX:SYSCALL-ERROR' with `ENOSPC',
;;;;                    which the handle classifies as JSONL-DISK-FULL-ERROR.
;;;;   PTY disconnect   a SUBPROCESS-TERMINAL-HANDLE whose WRITE signals the
;;;;                    terminal-bash package's PTY-SESSION-EXITED-ERROR.
;;;;   budget exhaustion
;;;;                    the same adapter double answers a `:max-tokens' finish,
;;;;                    the provider's token-budget path, so the agent loop
;;;;                    closes the turn as `:max-tokens' with its partial
;;;;                    message instead of returning NIL.
;;;;
;;;; A test owns one FAULT-INJECTION record, arms a fault, and drives the real
;;;; service boundary.  The counters are what let a test prove a recovery was
;;;; attempted rather than silently skipped.

(in-package #:eikonal.harness.test-support.fault-injection)

;;; ---------------------------------------------------------------------------
;;; The fault registry
;;; ---------------------------------------------------------------------------

(defstruct (fault-injection
            (:constructor make-fault-injection
                (&key provider-status jsonl-corruption pty-disconnected-p
                      token-budget-exhausted-p (disk-full-writes 0))))
  "One test's arming of the five faults; all are off by default.

PROVIDER-STATUS is the HTTP status the adapter double fails with, or NIL for a
successful stream.  JSONL-CORRUPTION is `:NONE', `:HEADER', or `:COMMITTED-ROW'
and names what CORRUPT-JSONL-LOG writes.  PTY-DISCONNECTED-P is what the terminal
double's WRITE checks.  TOKEN-BUDGET-EXHAUSTED-P makes the adapter double answer a
`:MAX-TOKENS' finish, the provider's token-budget path.  DISK-FULL-WRITES is how
many more storage writes the double refuses with `ENOSPC'."
  (provider-status nil)
  (provider-attempts 0 :type fixnum)
  (token-budget-exhausted-p nil)
  (jsonl-corruption :none)
  (pty-disconnected-p nil)
  (pty-write-attempts 0 :type fixnum)
  (disk-full-writes 0 :type fixnum)
  (disk-full-signals 0 :type fixnum))

(defun inject-provider-failure (fault status)
  "Make FAULT's adapter fail every stream with HTTP STATUS."
  (setf (fault-injection-provider-status fault) status)
  fault)

(defun clear-provider-failure (fault)
  "Make FAULT's adapter stream a healthy response again."
  (setf (fault-injection-provider-status fault) nil)
  fault)

(defun inject-jsonl-corruption (fault mode)
  "Make CORRUPT-JSONL-LOG write MODE: `:HEADER' or `:COMMITTED-ROW'."
  (setf (fault-injection-jsonl-corruption fault) mode)
  fault)

(defun inject-pty-disconnect (fault)
  "Make FAULT's terminal double refuse the next write as a disconnect."
  (setf (fault-injection-pty-disconnected-p fault) t)
  fault)

(defun reconnect-pty (fault)
  "Reconnect FAULT's terminal double, so a retried write succeeds."
  (setf (fault-injection-pty-disconnected-p fault) nil)
  fault)

(defun inject-disk-full (fault &key (writes 1))
  "Make FAULT's storage double refuse the next WRITES writes with `ENOSPC'."
  (setf (fault-injection-disk-full-writes fault) writes)
  fault)

(defun inject-token-budget-exhaustion (fault &key (exhausted t))
  "Make FAULT's adapter answer a `:MAX-TOKENS' finish while EXHAUSTED.

This is the provider's token-budget path: the provider stops because the output
cap was reached, not because the transport failed.  The agent loop records it as
`turn/end :kind :max-tokens' and keeps the partial assistant message, which is the
documented degradation."
  (setf (fault-injection-token-budget-exhausted-p fault) exhausted)
  fault)

;;; ---------------------------------------------------------------------------
;;; Provider 500: an LLM adapter double
;;; ---------------------------------------------------------------------------

(defparameter +fault-provider+ "fault-provider"
  "The provider route every fault adapter registers under.")

(defparameter +fault-model+ "fault-model"
  "The exact model id every fault adapter answers for.")

(defparameter +fault-healthy-script+
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text "ok")
          (list :type :block-end :index 0 :block (list :type :text :text "ok"))
          (list :type :finish :reason (list :kind :stop)))
  "The chunk vector the adapter double answers when no provider fault is armed.")

(defparameter +fault-token-budget-script+
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text "partial answer")
          (list :type :block-end :index 0 :block (list :type :text :text "partial answer"))
          (list :type :usage :usage (list :input-tokens 10 :output-tokens 16))
          (list :type :finish :reason (list :kind :max-tokens)))
  "The chunk vector the adapter double answers when the token budget is spent.

The text block is complete and the finish reason says the provider stopped at the
cap; the loop settles the partial assistant message and closes the turn as
`:max-tokens' instead of discarding it or reporting success.")

(defclass fault-adapter (llm-adapter)
  ((fault :initarg :fault :reader fault-adapter-fault))
  (:documentation
   "An adapter whose only failure mode is FAULT's provider-status.

Unlike the suites' programmable stub, this double exists to be armed by a test:
it answers the healthy script when the status is NIL and signals a typed
LLM-ERROR with that status otherwise.  Every attempt is counted on FAULT."))

(defmethod adapter-provider-info ((adapter fault-adapter) provider)
  (declare (ignore adapter))
  (list :id provider :name "Fault Provider"))

(defmethod adapter-stream ((adapter fault-adapter) options &key on-chunk)
  (declare (ignore on-chunk))
  (let* ((fault (fault-adapter-fault adapter))
         (status (fault-injection-provider-status fault)))
    (incf (fault-injection-provider-attempts fault))
    (cond
      ((fault-injection-token-budget-exhausted-p fault) +fault-token-budget-script+)
      (status
       (error (make-llm-error (format nil "provider returned HTTP ~d" status)
                              "PROVIDER_ERROR"
                              :status status)))
      (t +fault-healthy-script+))))

(defun make-provider-failing-adapter (fault)
  "An LLM-ADAPTER that fails with FAULT's provider status, or streams healthily."
  (make-instance 'fault-adapter :fault fault))

(defun fault-request (&key (provider +fault-provider+) (model +fault-model+)
                           (messages #()))
  "A minimal call request naming the fault adapter's route."
  (list :provider provider :model model :messages messages))

;;; ---------------------------------------------------------------------------
;;; Shared JSONL fixtures
;;; ---------------------------------------------------------------------------

(defun fault-header (id &optional (cwd "/work"))
  "One minimal logical header for ID under CWD."
  (append (list :version +session-format-version+ :id id :created-at 1000)
          (when cwd (list :cwd cwd))
          (list :is-seeded nil :delegation-depth 0)))

(defun fault-turn-start (seq)
  "One committed `turn/start' event."
  (list :type :turn/start :seq seq :time (1+ seq) :data (list :turn 1)))

(defun fault-turn-end (seq)
  "One committed `turn/end' event."
  (list :type :turn/end :seq seq :time (1+ seq)
        :data (list :turn 1 :reason (list :kind :completed))))

(defun fault-log ()
  "One complete turn, the minimal accepted log."
  (vector (fault-turn-start 0) (fault-turn-end 1)))

(defun fault-second-turn (&optional (start 2))
  "A batch continuing FAULT-LOG, for the append-after-repair cases."
  (vector (fault-turn-start start) (fault-turn-end (1+ start))))

;;; ---------------------------------------------------------------------------
;;; Disk-full: a JSONL storage double
;;; ---------------------------------------------------------------------------

(defclass fault-storage ()
  ((fault :initarg :fault :reader fault-storage-fault)
   (events :initform '() :accessor fault-storage-events)
   (materialized-p :initform nil :accessor fault-storage-materialized-p)
   (refused-p :initform nil :accessor fault-storage-refused-p))
  (:documentation
   "The JSONL storage protocol with FAULT's disk-full injection.

A refused write signals a real `SB-POSIX:SYSCALL-ERROR' carrying `ENOSPC', which
is the shape the production file mechanics raise; the handle's append boundary is
what classifies it, so this double never has to know the typed condition.  A
successful write records the events, which is what a case asserts against."))

(defun make-fault-storage (fault)
  "One storage protocol implementation armed with FAULT's disk-full counter."
  (make-instance 'fault-storage :fault fault))

(defmethod jsonl-storage-persist-batch ((storage fault-storage) header events
                                        materialized inherited-event-count)
  (declare (ignore header materialized inherited-event-count))
  (let ((fault (fault-storage-fault storage)))
    (when (plusp (fault-injection-disk-full-writes fault))
      (decf (fault-injection-disk-full-writes fault))
      (incf (fault-injection-disk-full-signals fault))
      (setf (fault-storage-refused-p storage) t)
      (error (make-condition 'sb-posix:syscall-error :errno sb-posix:enospc)))
    (setf (fault-storage-refused-p storage) nil
          (fault-storage-events storage)
          (append (fault-storage-events storage) (coerce events 'list))
          (fault-storage-materialized-p storage) t)
    (values)))

(defmethod jsonl-storage-persist-header ((storage fault-storage) header inherited-event-count)
  (declare (ignore header inherited-event-count))
  (setf (fault-storage-materialized-p storage) t)
  (values))

(defmethod jsonl-storage-truncate-torn-tail ((storage fault-storage) header truncate-to
                                             &optional reason)
  (declare (ignore storage header truncate-to reason))
  (values))

(defmethod jsonl-storage-resolve-current-log ((storage fault-storage) id &key signal)
  (declare (ignore storage id signal))
  nil)

(defmethod jsonl-storage-read-stored-log ((storage fault-storage) path expected-id &key signal)
  (declare (ignore path expected-id signal))
  (list :event-state :detached
        :events (coerce (fault-storage-events storage) 'vector)))

(defmethod jsonl-storage-has-pending-session ((storage fault-storage) id)
  (declare (ignore storage id))
  nil)

(defmethod jsonl-storage-acquire-write-lease ((storage fault-storage) header)
  "Answer no lease: these cases are about the write path, not cross-process locking."
  (declare (ignore storage header))
  nil)

(defmethod jsonl-storage-release-handle ((storage fault-storage) handle materialized)
  (declare (ignore handle materialized))
  (values))

;;; ---------------------------------------------------------------------------
;;; A real JSONL backend on a scratch root
;;; ---------------------------------------------------------------------------

(defstruct (jsonl-fixture (:constructor %make-jsonl-fixture))
  "A directly constructed native JSONL backend and the scratch root behind it."
  root
  context
  backend)

(defun %scratch-root ()
  "A fresh owner-only directory under the temporary directory."
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-fault-~6,'0x" base (random #x1000000))
        unless (probe-file path)
          do (ensure-directories-exist (concatenate 'string path "/"))
             (sb-posix:chmod path #o700)
             (return path)))

(defun make-jsonl-fixture (&key (compression :none) root)
  "Construct the native JSONL backend on a fresh scratch ROOT.

The backend is built directly rather than mounted as a service: these cases
exercise create/open/append, not live session routing, so ACTIVATE's listeners
are not part of the fault."
  (let* ((root (or root (%scratch-root)))
         (context (make-context :name "fault-injection"))
         (backend (make-jsonl-session-persistence
                   :context context
                   :configuration (list :root root :compression compression))))
    (%make-jsonl-fixture :root root :context context :backend backend)))

(defun dispose-jsonl-fixture (fixture)
  "Delete FIXTURE's scratch root."
  (uiop:delete-directory-tree (uiop:ensure-directory-pathname (jsonl-fixture-root fixture))
                              :validate t :if-does-not-exist :ignore)
  (values))

;;; ---------------------------------------------------------------------------
;;; JSONL corruption
;;; ---------------------------------------------------------------------------

(defun corrupt-jsonl-file (path &key (mode :committed-row))
  "Damage the artifact at PATH the way a bad writer or a crash would.

`:HEADER' replaces the whole file with an unparsable record, which is an explicit
corruption the read path must refuse.  `:COMMITTED-ROW' appends one complete,
unparsable record after the committed prefix, which the scan must stop at and
report as corruption rather than as a crash tail."
  (ecase mode
    (:header
     (with-open-file (stream path :direction :output :if-exists :supersede
                                  :element-type '(unsigned-byte 8))
       (write-sequence (sb-ext:string-to-octets "{not json" :external-format :utf-8)
                       stream)
       (write-byte (char-code #\Newline) stream)))
    (:committed-row
     (with-open-file (stream path :direction :output :if-exists :append
                                  :element-type '(unsigned-byte 8))
       (write-sequence (sb-ext:string-to-octets
                        (format nil "{not json~%") :external-format :utf-8)
                       stream))))
  path)

(defun corrupt-jsonl-log (fault backend id &key (cwd "/work"))
  "Apply FAULT's JSONL-CORRUPTION mode to session ID's current artifact."
  (let ((path (log-path (jsonl-session-persistence-root backend) cwd id
                        (jsonl-session-persistence-compression backend))))
    (corrupt-jsonl-file path :mode (fault-injection-jsonl-corruption fault))))

;;; ---------------------------------------------------------------------------
;;; PTY disconnect: a terminal-handle double
;;; ---------------------------------------------------------------------------

(defclass fault-pty (subprocess-terminal-handle)
  ((fault :initarg :fault :reader fault-pty-fault))
  (:documentation
   "A terminal process double that reports a disconnected PTY.

WRITE signals the terminal-bash package's own PTY-SESSION-EXITED-ERROR — the same
condition a live shell's exit produces — and DONE answers the exit outcome a
disconnected terminal reads back."))

(defmethod subprocess-terminal-write ((pty fault-pty) data)
  (declare (ignore data))
  (let ((fault (fault-pty-fault pty)))
    (incf (fault-injection-pty-write-attempts fault))
    (when (fault-injection-pty-disconnected-p fault)
      (error 'pty-session-exited-error))
    (values)))

(defmethod subprocess-terminal-done ((pty fault-pty))
  (declare (ignore pty))
  (list :status :exited :exit-code nil :signal :sighup))

(defun make-fault-pty (fault)
  "A live terminal handle for FAULT, or a disconnected one when armed."
  (make-instance 'fault-pty :fault fault :pid 1234 :output nil))

(defun fault-pty-disconnect (pty)
  "Arm PTY's fault, so the next write reports a disconnect."
  (inject-pty-disconnect (fault-pty-fault pty))
  pty)

(defun fault-pty-reconnect (pty)
  "Reconnect PTY, so a retried write succeeds."
  (reconnect-pty (fault-pty-fault pty))
  pty)
