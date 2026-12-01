;;;; session.lisp --- the persistent PTY session
;;;;
;;;; Port of `terminal/terminal-bash/src/session.ts', including the UTF-8 decoder
;;;; at the top of that file, the `BoundedTextBuffer' it uses (in BUFFER.LISP),
;;;; and the `LocalSendOperation' it hands back.  One provider-owned terminal
;;;; process, bounded scrollback, a readiness contract built on bash's own OSC
;;;; prompt marker, terminal-protocol replies, and teardown.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   A promise is a call, and the send runs on its own thread
;;;;     `startSend' answers synchronously and `beginSend' plus `pollReadiness'
;;;;     run as continuations: the pre-write inspection, the write, and then a
;;;;     chain of `setTimeout' polls.  A Common Lisp caller cannot be resumed, so
;;;;     the same sequence runs on a thread START-SEND starts, and DONE waits on a
;;;;     condition variable until it settles.  SCHEDULE-POLL and STOP-POLLING
;;;;     collapse into that thread's own loop: there is no poll slot to take, and
;;;;     no `pollingReady' to reconcile.
;;;;   `AbortSignal' is observed at the poll loop instead of by a listener
;;;;     The original subscribes with `signal.addEventListener('abort', …)' and the
;;;;     listener cancels the operation.  A one-way latch needs no listener: the
;;;;     poll loop asks ABORT-SIGNAL-ABORTED-P each round and performs the same
;;;;     cancel when it has fired.  The cost is that a signal arriving while the
;;;;     poll loop is asleep waits out that sleep, which is the poll interval the
;;;;     deadline already tolerated.
;;;;   The emulator is a narrow responder, and its work is counted synchronously
;;;;     `@xterm/headless' parses asynchronously and the session counts
;;;;     `emulatorWrites' and `pendingResponseWrites' to know when it is quiet.
;;;;     PROTOCOL.LISP parses synchronously on the reader thread, so one counter of
;;;;     in-flight protocol work is the whole of it, and
;;;;     DRAIN-TERMINAL-PROTOCOL waits for it to reach zero.
;;;;   `output' is a binary stream read by a thread
;;;;     The original subscribes to a `PassThrough'.  The terminal seam exposes a
;;;;     Common Lisp binary stream, so a reader thread drains it, decodes UTF-8
;;;;     incrementally, and feeds the responder and the sanitizer in the order the
;;;;     original feeds them.
;;;;   Invalid UTF-8 is replaced by a hand-written decoder
;;;;     `TextDecoder' with `stream: true' replaces an invalid sequence with
;;;;     U+FFFD and carries a partial one across chunks.  An external-format cannot
;;;;     be told to do that, so the decoder is here, with the HTML standard's
;;;;     rules for the cases this port sees: a bad lead byte, a bad continuation,
;;;;     an overlong or surrogate-bearing sequence, and an incomplete tail all
;;;;     become U+FFFD.
;;;;     One counting difference remains: where a lead byte's SECOND byte is out of
;;;;     its legal range (`E0 80 80', `ED A0 80', `F0 80 80 80'), `TextDecoder'
;;;;     emits one replacement per maximal subpart — three or four of them — while
;;;;     this decoder consumes the whole sequence and emits one.  Only the number of
;;;;     replacement characters in the rendered text differs; the decoder is not
;;;;     restructured for it because that needs a per-lead continuation bound.
;;;;   The shell's own activity integration is not requested
;;;;     `terminal-bash' never reads `inspectActivity' — it reads the OSC marker
;;;;     and the foreground group — so the spawn leaves `:shell-activity' off and
;;;;     the provider tears the terminal down as soon as it exits, exactly as the
;;;;     original's unrequested integration does.

(in-package #:eikonal.harness.terminal.terminal-bash)

(defparameter +reader-chunk-bytes+ (* 64 1024)
  "The largest read the session's reader thread makes from the terminal at once.")

(alexandria:define-constant +reader-poll-seconds+ 0.01
  :test #'equalp
  :documentation "How long the reader sleeps when the terminal's descriptor has nothing ready.")

;;; ---------------------------------------------------------------------------
;;; The incremental UTF-8 decoder
;;; ---------------------------------------------------------------------------

(defstruct (decoder-state (:conc-name %decoder-))
  "The decoder's carry across chunks: a partial sequence's width and value.

NEED is how many continuation bytes are still outstanding, CODE the value
accumulated so far, and MIN the smallest value the sequence may encode, which is
what rejects an overlong form."
  (need 0 :type fixnum)
  (code 0 :type fixnum)
  (min 0 :type fixnum))

(defclass utf8-decoder ()
  ((state :initform (make-decoder-state) :reader %decoder-state))
  (:documentation
   "A streaming UTF-8 decoder that replaces every malformed sequence with U+FFFD.

Malformed covers the four cases the HTML standard names and this port sees: a
lead byte with no valid range, a continuation byte outside `10xxxxxx', a sequence
encoding an overlong or surrogate value, and a sequence the stream ends in the
middle of."))

(defun %decoder-into (decoder octets count out)
  "Decode OCTETS[0,COUNT) through DECODER into the stream OUT."
  (let ((state (%decoder-state decoder))
        (index 0))
    (loop while (< index count)
          do (let ((byte (aref octets index)))
               (cond
                 ((zerop (%decoder-need state))
                  (incf index)
                  (cond
                    ((< byte #x80) (write-char (code-char byte) out))
                    ((<= #xC2 byte #xDF)
                     (setf (%decoder-code state) (logand byte #x1F)
                           (%decoder-need state) 1
                           (%decoder-min state) #x80))
                    ((<= #xE0 byte #xEF)
                     (setf (%decoder-code state) (logand byte #x0F)
                           (%decoder-need state) 2
                           (%decoder-min state) #x800))
                    ((<= #xF0 byte #xF4)
                     (setf (%decoder-code state) (logand byte #x07)
                           (%decoder-need state) 3
                           (%decoder-min state) #x10000))
                    (t (write-char (code-char #xFFFD) out))))
                 ((<= #x80 byte #xBF)
                  (incf index)
                  (setf (%decoder-code state)
                        (logior (ash (%decoder-code state) 6)
                                (logand byte #x3F)))
                  (decf (%decoder-need state))
                  (when (zerop (%decoder-need state))
                    (let ((code (%decoder-code state)))
                      (write-char (if (or (< code (%decoder-min state))
                                          (<= #xD800 code #xDFFF)
                                          (> code #x10FFFF))
                                      (code-char #xFFFD)
                                      (code-char code))
                                  out))))
                 (t
                  ;; An unexpected byte ends this sequence as one replacement
                  ;; character and is read again on its own, which is the
                  ;; standard's maximal-subpart rule for the case.
                  (setf (%decoder-need state) 0)
                  (write-char (code-char #xFFFD) out)))))
    nil))

(defun %decoder-feed (decoder octets count)
  "Decode OCTETS[0,COUNT) and answer the text it produced."
  (let ((out (make-string-output-stream)))
    (%decoder-into decoder octets count out)
    (get-output-stream-string out)))

(defun %decoder-finish (decoder)
  "Flush DECODER at end of stream, replacing an incomplete tail with U+FFFD."
  (let ((state (%decoder-state decoder)))
    (prog1 (if (plusp (%decoder-need state))
               (string (code-char #xFFFD))
               "")
      (setf (%decoder-need state) 0))))

;;; ---------------------------------------------------------------------------
;;; One live send
;;; ---------------------------------------------------------------------------

(defun pty-session-now-ms ()
  "A monotonic millisecond reading, for the readiness windows this file measures."
  (floor (* 1000 (get-internal-real-time)) internal-time-units-per-second))

(defclass send-operation-local (terminal-send-operation)
  ((session :initarg :session :reader %operation-session)
   (output-buffer :initarg :output-buffer :reader operation-output-buffer)
   (started-at :initarg :started-at :reader operation-started-at)
   (lock :initform (eikonal.harness.threads:make-mutex :name "terminal-bash operation")
         :reader %operation-lock)
   (queue :initform (eikonal.harness.threads:make-waitqueue :name "terminal-bash operation")
          :reader %operation-queue)
   (buffer-lock :initform (eikonal.harness.threads:make-mutex :name "terminal-bash operation buffer")
                :reader %operation-buffer-lock)
   (settled :initform nil :accessor %operation-settled)
   (result :initform nil :accessor %operation-result)
   (failure :initform nil :accessor %operation-failure)
   (cancel-requested :initform nil :accessor operation-cancel-requested)
   (initial-foreground-pgid :initform nil :accessor %operation-initial-pgid)
   (initial-foreground-left-wait :initform t :accessor %operation-initial-left-wait))
  (:documentation
   "One live backend-owned send, and the only one its session may have in flight.

OUTPUT-BUFFER retains this operation's own bounded output, separate from the
session's scrollback, so READ-OUTPUT can consume exactly what this send produced
however often the caller asks."))

(defun %operation-append (operation text)
  "Append TEXT to OPERATION's own output, for its caller to consume."
  (eikonal.harness.threads:with-mutex ((%operation-buffer-lock operation))
    (bounded-text-buffer-append (operation-output-buffer operation) text)))

(defun operation-settle (operation wait-reason session-status inherited-truncation)
  "Settle OPERATION, unless it has already settled.

INHERITED-TRUNCATION is the session's scrollback truncation, which the result
reports alongside the operation's own: either bound dropping output is the fact
the caller reads."
  (eikonal.harness.threads:with-mutex ((%operation-lock operation))
    (unless (%operation-settled operation)
      ;; The claim and the result it publishes are one critical section: with the
      ;; claim in one and the result in another, two concurrent settlers both pass
      ;; the guard and the second overwrites the first's result.  The viewport is a
      ;; SNAPSHOT, as the original's `snapshot()' is: the operation's buffer is not
      ;; consumed until READ-OUTPUT asks, so a caller that reads the operation after
      ;; DONE still sees the increment this settlement published.
      (let ((read (eikonal.harness.threads:with-mutex ((%operation-buffer-lock operation))
                    (bounded-text-buffer-look (operation-output-buffer operation)))))
        (setf (%operation-settled operation) t
              (%operation-result operation)
              (list :viewport (getf read :delta)
                    :wait-reason wait-reason
                    :session-status session-status
                    :truncated (or (getf read :truncated) inherited-truncation)))
        (eikonal.harness.threads:condition-broadcast (%operation-queue operation)))))
  nil)

(defun operation-fail (operation condition)
  "Fail OPERATION with CONDITION, unless it has already settled."
  (eikonal.harness.threads:with-mutex ((%operation-lock operation))
    (unless (%operation-settled operation)
      (setf (%operation-settled operation) t
            (%operation-failure operation) condition)
      (eikonal.harness.threads:condition-broadcast (%operation-queue operation))))
  nil)

(defmethod terminal-send-operation-done ((operation send-operation-local))
  (eikonal.harness.threads:with-mutex ((%operation-lock operation))
    (loop until (%operation-settled operation)
          do (eikonal.harness.threads:condition-wait (%operation-queue operation)
                                       (%operation-lock operation)))
    (let ((failure (%operation-failure operation)))
      (if failure
          (error failure)
          (%operation-result operation)))))

(defmethod terminal-send-operation-read-output ((operation send-operation-local))
  (eikonal.harness.threads:with-mutex ((%operation-buffer-lock operation))
    (bounded-text-buffer-consume (operation-output-buffer operation))))

(defmethod terminal-send-operation-settled-p ((operation send-operation-local))
  (eikonal.harness.threads:with-mutex ((%operation-lock operation))
    (%operation-settled operation)))

(defmethod terminal-send-operation-cancel ((operation send-operation-local))
  (let ((delivered nil))
    (eikonal.harness.threads:with-mutex ((%operation-lock operation))
      (unless (%operation-settled operation)
        (setf (operation-cancel-requested operation) t
              delivered t)))
    (when delivered
      (%session-interrupt (%operation-session operation) operation))
    delivered))

(defun %operation-set-initial-foreground (operation foreground)
  "Record the foreground group as it stood before this send wrote anything.

`acceptsStdinWait' compares later observations against these two facts, because
the same group may still expose the wait that existed before the write."
  (setf (%operation-initial-pgid operation) (getf foreground :process-group-id)
        (%operation-initial-left-wait operation)
        (not (eq (getf foreground :input-waiting) t)))
  nil)

(defun operation-accepts-stdin-wait (operation process-group-id waiting)
  "Whether WAITING on PROCESS-GROUP-ID is post-write evidence for OPERATION.

A different group's read is evidence at once.  The initial group's own read is
evidence only once that group has been seen to leave the wait at least once, which
is what makes a holdover read not count as this send's answer."
  (unless (eql process-group-id (%operation-initial-pgid operation))
    (return-from operation-accepts-stdin-wait (and waiting t)))
  (unless waiting
    (setf (%operation-initial-left-wait operation) t))
  (and waiting (%operation-initial-left-wait operation) t))

;;; ---------------------------------------------------------------------------
;;; The session
;;; ---------------------------------------------------------------------------

(defclass local-pty-session (terminal-backend-session)
  ((terminal :initarg :terminal :reader pty-session-terminal)
   (config :initarg :config :reader pty-session-config)
   (motd-text :initform "" :accessor %session-motd-text)
   (sanitizer :initarg :sanitizer :reader pty-session-sanitizer)
   (protocol :initarg :protocol :reader pty-session-protocol)
   (scrollback :initarg :scrollback :reader pty-session-scrollback)
   (decoder :initform (make-instance 'utf8-decoder) :reader %session-decoder)
   (lock :initform (eikonal.harness.threads:make-mutex :name "terminal-bash session")
         :reader %session-lock)
   (queue :initform (eikonal.harness.threads:make-waitqueue :name "terminal-bash session")
          :reader %session-queue)
   (status :initform '(:kind :running) :accessor pty-session-status)
   (active :initform nil :accessor pty-session-active)
   (interrupting :initform nil :accessor %session-interrupting)
   (prompt-seen :initform nil :accessor pty-session-prompt-seen)
   (prompt-text-seen :initform nil :accessor pty-session-prompt-text-seen)
   (prompt-tail :initform "" :accessor pty-session-prompt-tail)
   (shell-pgid :initform nil :accessor pty-session-shell-pgid)
   (initializing :initform nil :accessor pty-session-initializing)
   (last-output-at :initform 0 :accessor %session-last-output-at)
   (closing :initform nil :accessor pty-session-closing)
   (close-done :initform nil :accessor %session-close-done)
   (close-error :initform nil :accessor %session-close-error)
   (transport-failure :initform nil :accessor pty-session-transport-failure)
   (protocol-pending :initform 0 :accessor %session-protocol-pending)
   (protocol-closed :initform nil :accessor %session-protocol-closed)
   (write-in-flight :initform nil :accessor %session-write-in-flight)
   (last-write-ok :initform t :accessor %session-last-write-ok)
   (output-ended :initform nil :accessor pty-session-output-ended)
   (reader-thread :initform nil :accessor %session-reader-thread)
   (watcher-thread :initform nil :accessor %session-watcher-thread))
  (:documentation
   "One local persistent shell, as its backend owns it.

MOTD and PID are the base class's.  The reader thread owns output: it decodes,
answers the terminal protocol, sanitizes, and appends to both the scrollback and
whichever send is active.  The watcher owns the process's end: it settles the
active send as `session_exit' once the output that preceded the exit has been
appended.  Every other member is guarded by LOCK."))

(defmacro %with-lock ((session) &body body)
  "Run BODY holding SESSION's lock.  Callers must not nest this."
  `(eikonal.harness.threads:with-mutex ((%session-lock ,session)) ,@body))

(defun make-local-pty-session (terminal config)
  "A session over an already-spawned TERMINAL, running CONFIG's bounds."
  (let ((config (make-terminal-bash-config config)))
    (make-instance 'local-pty-session
                   :terminal terminal
                   :config config
                   :pid (subprocess-terminal-pid terminal)
                   :sanitizer
                   (make-sanitizer (terminal-bash-config-max-read-bytes config))
                   :protocol
                   (make-protocol-responder
                    :cols (terminal-bash-config-cols config)
                    :rows (terminal-bash-config-rows config))
                   :scrollback
                   (make-bounded-text-buffer
                    :max-bytes (terminal-bash-config-scrollback-max-bytes config)
                    :max-lines (terminal-bash-config-scrollback-lines config)))))

(defmethod terminal-backend-session-motd ((session local-pty-session))
  "The bounded startup output captured before publication.

The base class declares this member as a reader over a slot fixed at
construction; a shell's banner is only known once the shell has run, so the slot
lives on this class and the reader is a method on it.  See the base class's own
docstring for what the member means."
  (%session-motd-text session))

(defmethod initialize-instance :after ((session local-pty-session) &key &allow-other-keys)
  "Start the output reader and the exit watcher.

Both belong to the session and end with it; a session whose terminal never exits
is torn down by CLOSE, which is what joins them."
  (%with-lock (session)
    (setf (%session-last-output-at session) (pty-session-now-ms)))
  (setf (%session-reader-thread session)
        (eikonal.harness.threads:make-thread (lambda () (%session-reader-loop session))
                               :name "terminal-bash reader")
        (%session-watcher-thread session)
        (eikonal.harness.threads:make-thread (lambda () (%session-watcher-loop session))
                               :name "terminal-bash watcher"))
  nil)

;;; ---------------------------------------------------------------------------
;;; Output
;;; ---------------------------------------------------------------------------

(defun %session-reader-read (fd buffer)
  "Read once from FD into BUFFER, answering one of four outcomes.

Answers `:AGAIN` for a signal-interrupted or would-block read, `:END` for the
terminal's own end — zero octets, or the EIO a pty master answers once its slave
side is gone — a cons `(:OCTETS . N)` for a short read, and the condition itself
for any other failure.

The descriptor is read directly rather than through the seam's stream: a Common
Lisp `read-sequence' fills its whole buffer before it answers, which would hold a
prompt until the buffer had accumulated or the terminal had exited.  Nothing else
reads that stream, so its own buffer stays empty and the two never interleave."
  (handler-case
      (cons :octets (sb-sys:with-pinned-objects (buffer)
                      (sb-posix:read fd (sb-sys:vector-sap buffer)
                                     (length buffer))))
    (sb-posix:syscall-error (condition)
      (let ((errno (sb-posix:syscall-errno condition)))
        (cond ((eql errno sb-posix:eagain) :again)
              ((eql errno sb-posix:eintr) :again)
              ((eql errno sb-posix:eio) :end)
              (t condition))))))

(defun %session-reader-loop (session)
  "Drain SESSION's terminal output until it ends."
  (let* ((stream (subprocess-terminal-output (pty-session-terminal session)))
         (fd (sb-sys:fd-stream-fd stream))
         (buffer (make-array +reader-chunk-bytes+ :element-type '(unsigned-byte 8)))
         (ended nil))
    (unwind-protect
         (loop
           (let ((outcome (%session-reader-read fd buffer)))
             (cond
               ((eq outcome :again) (sleep +reader-poll-seconds+))
               ((eq outcome :end) (setf ended t) (return))
               ((consp outcome)
                (let ((count (cdr outcome)))
                  (if (zerop count)
                      (progn (setf ended t) (return))
                      (%session-on-output-bytes session buffer count))))
               (t
                (pty-session-on-transport-failure session outcome)
                (return)))))
      (when ended
        (%session-on-output-end session))
      (%with-lock (session)
        (setf (pty-session-output-ended session) t)
        (eikonal.harness.threads:condition-broadcast (%session-queue session))))))

(defun %session-on-output-bytes (session buffer count)
  "Decode and consume one chunk of terminal output."
  (let ((data (%decoder-feed (%session-decoder session) buffer count)))
    (when (plusp (length data))
      (%session-on-decoded-data session data)))
  nil)

(defun %session-on-decoded-data (session data)
  "Answer the terminal protocol, then sanitize and retain DATA.

The protocol's work is counted around the whole of it — parse and reply — so a
readiness observation that lands in the middle of either waits rather than
settling on a foreground state the reply is about to change."
  (%with-lock (session) (incf (%session-protocol-pending session)))
  (unwind-protect
       (progn
         (dolist (response (protocol-responder-push (pty-session-protocol session) data))
           (handler-case
               (subprocess-terminal-write (pty-session-terminal session) response)
             (error (condition)
               (unless (or (%session-protocol-closed session)
                           (pty-session-closing session))
                 (pty-session-on-transport-failure session condition)))))
         (pty-session-on-data session data))
    (%with-lock (session)
      (decf (%session-protocol-pending session))
      (eikonal.harness.threads:condition-broadcast (%session-queue session)))
    (%release-settled-active session)))

(defun pty-session-protocol-work-pending-p (session)
  "Whether SESSION has terminal-protocol work the readiness loop must wait for."
  (%with-lock (session) (plusp (%session-protocol-pending session))))

(defun pty-session-drain-protocol (session)
  "Wait until SESSION's terminal-protocol replies have all been written."
  (%with-lock (session)
    (loop until (zerop (%session-protocol-pending session))
          do (eikonal.harness.threads:condition-wait (%session-queue session)
                                       (%session-lock session))))
  nil)

(defun %session-inspect-after-protocol (session)
  "Inspect the foreground only once protocol activity is quiet for the whole read."
  (loop
    (when (pty-session-protocol-work-pending-p session)
      (pty-session-drain-protocol session))
    (let ((foreground (subprocess-terminal-inspect-foreground
                       (pty-session-terminal session))))
      (unless (pty-session-protocol-work-pending-p session)
        (return foreground)))))

(defun pty-session-on-data (session data)
  "Sanitize DATA, retain its printable text, and track the controlled prompt.

Carries split sequences, CRLF, and the printable prompt tail across chunks, which
is what makes readiness detectable in a stream that arrives in arbitrary pieces."
  (let ((chunk (sanitizer-push (pty-session-sanitizer session) data)))
    (pty-session-append-output session (sanitized-chunk-text chunk))
    (when (sanitized-chunk-prompt chunk)
      ;; Bash can print PROMPT_COMMAND before the kernel publishes its return to
      ;; the foreground group, so the marker is only retained here; the poll loop
      ;; is what accepts it, and only once bash owns the foreground.
      (%with-lock (session)
        (setf (pty-session-prompt-seen session) t
              (pty-session-prompt-tail session) ""
              (%session-last-output-at session) (pty-session-now-ms))))
    (when (and (pty-session-prompt-seen session)
               (sanitized-chunk-prompt-tail-p chunk))
      (%session-track-prompt-tail session (sanitized-chunk-prompt-tail chunk)))
    nil))

(defun %session-track-prompt-tail (session tail)
  "Fold TAIL into SESSION's printable-prompt evidence.

TAIL is the printable text after the latest marker in this chunk; extra printable
text past the prompt itself means the marker was not the last thing printed, so
the evidence is poisoned rather than accepted later."
  (let ((limit (1+ (length +controlled-prompt+))))
    (%with-lock (session)
      (let* ((current (pty-session-prompt-tail session))
             (remaining (max 0 (- limit (length current)))))
        (setf (pty-session-prompt-tail session)
              (concatenate 'string current
                           (subseq tail 0 (min remaining (length tail)))))
        (when (> (length tail) remaining)
          (setf (pty-session-prompt-tail session)
                (concatenate 'string +controlled-prompt+ (string (code-char 0)))))
        (setf (pty-session-prompt-text-seen session)
              (string= (pty-session-prompt-tail session) +controlled-prompt+)))))
  nil)

(defun pty-session-append-output (session text)
  "Retain TEXT in SESSION's scrollback and in whichever send owns it."
  (when (plusp (length text))
    (%with-lock (session)
      (setf (%session-last-output-at session) (pty-session-now-ms)))
    (bounded-text-buffer-append (pty-session-scrollback session) text)
    (let ((operation (pty-session-active session)))
      (when operation
        (%operation-append operation text))))
  nil)

(defun pty-session-close-emulator (session)
  "Stop accepting terminal-protocol work on SESSION.

The counterpart of the original's `closeEmulator', which matters there because a
reply in flight could still reach a disposed emulator.  Here it is the flag a
reply's own error handler reads, so a write that fails after teardown began is not
reported as a transport failure."
  (%with-lock (session)
    (setf (%session-protocol-closed session) t)
    (eikonal.harness.threads:condition-broadcast (%session-queue session)))
  nil)

(defun %session-on-output-end (session)
  "Flush the decoder and the sanitizer, then stop the emulator.

End of output is itself a decoder boundary: an incomplete multibyte tail and a
trailing printable fragment both belong to the text the shell produced."
  (handler-case
      (%session-on-decoded-data session (%decoder-finish (%session-decoder session)))
    (error () nil))
  (handler-case
      (pty-session-append-output session (sanitizer-flush (pty-session-sanitizer session)))
    (error () nil))
  (pty-session-close-emulator session)
  nil)

;;; ---------------------------------------------------------------------------
;;; Transport failure
;;; ---------------------------------------------------------------------------

(defun pty-session-on-transport-failure (session condition)
  "Record the first transport failure, fail the active send, and stop the shell.

The first failure is the one kept: a later symptom of the same broken transport is
not what the caller should be told, and the original's `??=' says the same."
  (%with-lock (session)
    (unless (pty-session-transport-failure session)
      (setf (pty-session-transport-failure session) condition))
    (setf (pty-session-status session) '(:kind :exited :exit-code nil :signal nil)
          (%session-protocol-closed session) t)
    (eikonal.harness.threads:condition-broadcast (%session-queue session)))
  (%fail-active session condition)
  (handler-case (subprocess-terminal-terminate (pty-session-terminal session))
    (error () nil))
  nil)

;;; ---------------------------------------------------------------------------
;;; The exit watcher
;;; ---------------------------------------------------------------------------

(defun %session-watcher-loop (session)
  "Settle SESSION when its top-level process exits."
  (let ((outcome (handler-case (subprocess-terminal-done (pty-session-terminal session))
                   (error (condition) condition))))
    (when (typep outcome 'condition)
      (pty-session-on-transport-failure session outcome)
      (return-from %session-watcher-loop nil))
    ;; The reader owns the tail of the output; an exit is only the send's outcome
    ;; once the output that preceded it has been appended.
    (let ((deadline (+ (pty-session-now-ms)
                       (terminal-bash-config-dispose-grace-ms (pty-session-config session)))))
      (loop until (or (%with-lock (session) (pty-session-output-ended session))
                      (> (pty-session-now-ms) deadline))
            do (sleep 0.005)))
    (when (%with-lock (session) (pty-session-transport-failure session))
      (return-from %session-watcher-loop nil))
    (%with-lock (session)
      (setf (pty-session-status session)
            (list :kind :exited
                  :exit-code (getf outcome :exit-code)
                  :signal (getf outcome :signal))))
    (pty-session-settle-active session :session-exit))
  nil)

;;; ---------------------------------------------------------------------------
;;; Starting one send
;;; ---------------------------------------------------------------------------

(defmethod terminal-backend-session-start-send ((session local-pty-session) request)
  (let ((signal (terminal-send-request-signal request)))
    (%with-lock (session)
      (when (pty-session-closing session)
        (error 'pty-session-closing-error))
      (when (eq (getf (pty-session-status session) :kind) :exited)
        (error 'pty-session-exited-error))
      (let ((active (pty-session-active session)))
        (when (and active (not (terminal-send-operation-settled-p active)))
          (error 'pty-send-active-error
                 :draining (cond ((%session-write-in-flight session)
                                  " or draining provider write")
                                 ((eq (%session-interrupting session) active)
                                  " or draining foreground interrupt")
                                 (t nil)))))
      (when (and signal (abort-signal-aborted-p signal))
        (error 'pty-send-aborted-error))
      (let ((operation (make-instance 'send-operation-local
                                      :session session
                                      :started-at (pty-session-now-ms)
                                      :output-buffer
                                      (make-bounded-text-buffer
                                       :max-bytes (terminal-bash-config-max-read-bytes (pty-session-config session))))))
        (setf (pty-session-active session) operation)
        ;; A request that writes nothing (the startup probe) must not forget a
        ;; prompt the shell already printed: the prompt can arrive between the
        ;; spawn and this call, and resetting would then wait for output an idle
        ;; shell never produces until the absolute bound expires.  A request that
        ;; writes something does reset, because the readiness it waits for is the
        ;; prompt *after* that write.
        (when (or (terminal-send-request-submit request)
                  (plusp (length (or (terminal-send-request-text request) ""))))
          (%reset-readiness-evidence session))
        (eikonal.harness.threads:make-thread (lambda () (pty-session-run-send session operation request))
                               :name "terminal-bash send")
        operation))))

(defun %reset-readiness-evidence (session)
  "Forget the prompt and silence evidence of the previous send.  Caller holds LOCK."
  (setf (%session-last-output-at session) (pty-session-now-ms)
        (pty-session-prompt-seen session) nil
        (pty-session-prompt-text-seen session) nil
        (pty-session-prompt-tail session) "")
  nil)

(defun %session-write (session input)
  "Write INPUT to SESSION's terminal, publishing the in-flight flag around it.

The flag is what INTERRUPT waits on: a SIGINT delivered between the input's octets
and the shell's read of them would land on the wrong command."
  (%with-lock (session)
    (setf (%session-write-in-flight session) t
          (%session-last-write-ok session) t))
  (unwind-protect
       (handler-case (subprocess-terminal-write (pty-session-terminal session) input)
         (error (condition)
           (%with-lock (session) (setf (%session-last-write-ok session) nil))
           (error condition)))
    (%with-lock (session)
      (setf (%session-write-in-flight session) nil)
      (eikonal.harness.threads:condition-broadcast (%session-queue session)))
    (%release-settled-active session)))

(defun %session-await-active-write (session)
  "Wait out SESSION's in-flight write and answer whether it succeeded.

A send with no write to wait for answers T, which is what the original's
`activeWrite === undefined' check amounts to: there is nothing that could land
after the signal."
  (%with-lock (session)
    (loop until (not (%session-write-in-flight session))
          do (eikonal.harness.threads:condition-wait (%session-queue session)
                                       (%session-lock session)))
    (%session-last-write-ok session)))

(defun %session-send-may-proceed-p (session operation)
  "Whether OPERATION still owns SESSION and SESSION is not being torn down.

An interrupt deliberately does NOT make this false: the readiness loop is the only
poller this port has, so a loop that stopped while a SIGINT was in flight would
leave the operation unsettled forever.  POLL-STEP is what refuses to settle during
one, and the loop resumes as soon as the interrupt clears."
  (and (eq (pty-session-active session) operation)
       (not (pty-session-closing session))))

(defun pty-session-run-send (session operation request)
  "Inspect, write, and then poll for readiness, on the send's own thread."
  (let ((foreground nil))
    (handler-case
        (progn
          (when (pty-session-protocol-work-pending-p session)
            (pty-session-drain-protocol session))
          (setf foreground (subprocess-terminal-inspect-foreground
                            (pty-session-terminal session)))
          (when (pty-session-protocol-work-pending-p session)
            (setf foreground (%session-inspect-after-protocol session))))
      (error (condition)
        (when (pty-session-protocol-work-pending-p session)
          (pty-session-drain-protocol session))
        ;; A pre-write inspection failure must not release a send whose
        ;; cancellation owns it: the interrupt's in-flight signal could land on a
        ;; successor's foreground group.
        (when (and (eq (pty-session-active session) operation)
                   (not (pty-session-closing session))
                   (not (eq (%session-interrupting session) operation)))
          (%fail-active session condition))
        (return-from pty-session-run-send nil)))
    ;; Everything from the initial foreground on runs under one guard.  A failed
    ;; provider write, a failed readiness poll, or a failed foreground inspection
    ;; used to escape this thread, and an escaped failure never settles OPERATION:
    ;; DONE waits on it without a bound and the session's active slot stays taken,
    ;; so every later send refuses with PTY-SEND-ACTIVE-ERROR.  The original's
    ;; second `try' covers the same span; the failure reaches the caller through
    ;; DONE, which re-signals it.
    (handler-case
        (progn
          (when (not (%session-send-may-proceed-p session operation))
            (return-from pty-session-run-send nil))
          (%operation-set-initial-foreground operation foreground)
          (let ((input (concatenate 'string
                                    (or (terminal-send-request-text request) "")
                                    (if (terminal-send-request-submit request)
                                        (string #\Return)
                                        "")))
                (signal (terminal-send-request-signal request)))
            ;; Cancellation owns post-write signalling and reservation release, so
            ;; a cancelled send writes nothing it could not take back.  The signal
            ;; is re-read here because the pre-write inspection above can outlast
            ;; the cancellation: this port polls the signal where the original's
            ;; abort listener would already have set CANCEL-REQUESTED, and the
            ;; poll loop right below delivers the interrupt.
            (when (and (plusp (length input))
                       (not (operation-cancel-requested operation))
                       (not (and signal (abort-signal-aborted-p signal))))
              (%with-lock (session) (%reset-readiness-evidence session))
              (%session-write session input)))
          (when (and (%session-send-may-proceed-p session operation)
                     (terminal-send-operation-settled-p operation))
            (%release-settled-active session)
            (return-from pty-session-run-send nil))
          (when (%session-send-may-proceed-p session operation)
            (%session-poll-loop session operation request)))
      (error (condition)
        (when (and (eq (pty-session-active session) operation)
                   (not (pty-session-closing session)))
          (if (terminal-send-operation-settled-p operation)
              (%release-settled-active session)
              (%fail-active session condition))))))
  nil)

(defun %session-poll-loop (session operation request)
  "Poll SESSION's readiness until the send settles, times out, or loses its slot."
  (let* ((config (pty-session-config session))
         (interval (terminal-bash-config-poll-interval-ms config))
         (deadline (+ (operation-started-at operation) (terminal-bash-config-timeout-ms config)))
         (signal (terminal-send-request-signal request)))
    (loop
      ;; The caller's own cancellation, observed where the original's abort
      ;; listener would run.
      (when (and signal
                 (abort-signal-aborted-p signal)
                 (not (operation-cancel-requested operation)))
        (terminal-send-operation-cancel operation))
      (when (and (not (terminal-send-operation-settled-p operation))
                 (>= (pty-session-now-ms) deadline)
                 (eq (%with-lock (session) (pty-session-active session)) operation))
        ;; A timed-out send keeps its slot while a write, an interrupt, or a
        ;; protocol reply is still in flight, because releasing it would let a
        ;; successor's foreground be signalled by this send's canceller.
        (pty-session-settle-active
         session :timeout
         (or (%with-lock (session) (%session-write-in-flight session))
             (eq (%with-lock (session) (%session-interrupting session)) operation)
             (pty-session-protocol-work-pending-p session))))
      (unless (and (%with-lock (session) (pty-session-active session)) operation)
        (return))
      (when (terminal-send-operation-settled-p operation)
        (return))
      (sleep (/ interval 1000))
      (unless (%session-send-may-proceed-p session operation)
        (return))
      (handler-case (pty-session-poll-step session operation)
        (error (condition)
          (when (pty-session-protocol-work-pending-p session)
            (pty-session-drain-protocol session))
          (when (and (%session-send-may-proceed-p session operation)
                     (not (eq (%with-lock (session) (%session-interrupting session))
                              operation)))
            (%fail-active session condition))
          (return)))))
  nil)

(defun %poll-eligible-p (session operation)
  "Whether OPERATION still owns SESSION's readiness poll."
  (%with-lock (session)
    (and (eq (pty-session-active session) operation)
         (not (pty-session-closing session))
         (not (eq (%session-interrupting session) operation)))))

;;; ---------------------------------------------------------------------------
;;; The readiness step
;;; ---------------------------------------------------------------------------

(defun pty-session-poll-step (session operation)
  "Observe SESSION once and settle OPERATION if the observation justifies it.

Three outcomes settle a send: the shell is back at a prompt it owns with the
marker's printable tail intact, an exact syscall probe proves the foreground group
is waiting on input, or output has been silent past the idle bound.  A marker
alone is never enough — a foreground child inherits PROMPT_COMMAND, so silence
remains the bound on waiting for the shell to regain the foreground."
  (unless (%poll-eligible-p session operation)
    (return-from pty-session-poll-step nil))
  (when (eq (getf (%with-lock (session) (pty-session-status session)) :kind) :exited)
    (pty-session-settle-active session :session-exit)
    (return-from pty-session-poll-step nil))
  (when (pty-session-protocol-work-pending-p session)
    (pty-session-drain-protocol session))
  (let ((foreground (subprocess-terminal-inspect-foreground
                     (pty-session-terminal session))))
    (when (pty-session-protocol-work-pending-p session)
      (setf foreground (%session-inspect-after-protocol session)))
    (unless (%poll-eligible-p session operation)
      (return-from pty-session-poll-step nil))
    (let ((config (pty-session-config session)))
      (multiple-value-bind (idle-ms prompt-seen prompt-text-seen shell-pgid
                            startup-has-output)
          (%with-lock (session)
            (when (and (pty-session-prompt-seen session)
                       foreground
                       (null (pty-session-shell-pgid session)))
              (setf (pty-session-shell-pgid session) (getf foreground :process-group-id)))
            (values (- (pty-session-now-ms) (%session-last-output-at session))
                    (pty-session-prompt-seen session)
                    (pty-session-prompt-text-seen session)
                    (pty-session-shell-pgid session)
                    (or (not (pty-session-initializing session))
                        (not (bounded-text-buffer-empty-p
                              (pty-session-scrollback session))))))
        (when (and prompt-seen prompt-text-seen
                   (>= idle-ms (terminal-bash-config-poll-interval-ms config))
                   (eql (getf foreground :process-group-id) shell-pgid))
          (pty-session-settle-active session :stdin-read)
          (return-from pty-session-poll-step nil))
        (let ((elapsed (- (pty-session-now-ms) (operation-started-at operation)))
              (accepts (and startup-has-output
                            foreground
                            (operation-accepts-stdin-wait
                             operation
                             (getf foreground :process-group-id)
                             (getf foreground :input-waiting)))))
          (when (and (>= elapsed (terminal-bash-config-exact-probe-after-ms config)) accepts)
            (pty-session-settle-active session :stdin-read)
            (return-from pty-session-poll-step nil)))
        (let ((handoff (if prompt-seen (terminal-bash-config-handoff-grace-ms config) 0)))
          (when (and startup-has-output
                     (>= idle-ms (+ (terminal-bash-config-idle-silence-ms config) handoff)))
            (pty-session-settle-active session :inferred-idle)))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Settling, interrupting, and releasing the slot
;;; ---------------------------------------------------------------------------

(defun pty-session-settle-active (session wait-reason &optional retain-ownership)
  "Settle SESSION's active send and answer its RESULT, if there was one.

RETAIN-OWNERSHIP leaves the settled operation owning the slot, which is what a
timeout does while a provider write or an interrupt is still in flight; the write's
own completion releases it then."
  (let ((operation (%with-lock (session) (pty-session-active session))))
    (when operation
      (let ((truncated (bounded-text-buffer-truncated-p
                        (pty-session-scrollback session)))
            (status (%with-lock (session) (pty-session-status session))))
        (unless retain-ownership
          (%clear-active session operation))
        (operation-settle operation wait-reason status truncated)))))

(defun %clear-active (session operation)
  "Release SESSION's slot when OPERATION holds it."
  (%with-lock (session)
    (when (eq (pty-session-active session) operation)
      (when (eq (%session-interrupting session) operation)
        (setf (%session-interrupting session) nil))
      (setf (pty-session-active session) nil)
      (eikonal.harness.threads:condition-broadcast (%session-queue session))))
  nil)

(defun %release-settled-active (session)
  "Release SESSION's slot when the operation holding it has settled and is quiet.

A settled send still owns the slot until its provider write, its interrupt, and its
protocol replies are all finished; releasing it earlier is what would let a
successor's foreground be signalled by this send's canceller."
  (%with-lock (session)
    (let ((operation (pty-session-active session)))
      (when (and operation
                 (terminal-send-operation-settled-p operation)
                 (not (%session-write-in-flight session))
                 (not (eq (%session-interrupting session) operation))
                 (zerop (%session-protocol-pending session)))
        (setf (pty-session-active session) nil)
        (eikonal.harness.threads:condition-broadcast (%session-queue session)))))
  nil)

(defun %fail-active (session condition)
  "Fail SESSION's active send with CONDITION, releasing the slot."
  (let ((operation (%with-lock (session) (pty-session-active session))))
    (when operation
      (%clear-active session operation)
      (operation-fail operation condition)))
  nil)

(defun %session-interrupt (session operation)
  "Deliver SIGINT to OPERATION's foreground group once its write has landed.

The signal is what settles the send: the shell returns to its prompt and the poll
loop sees it.  A write that failed is not followed by a signal, because there is
nothing to interrupt."
  (unless (eq (%with-lock (session) (pty-session-active session)) operation)
    (return-from %session-interrupt nil))
  (%with-lock (session) (setf (%session-interrupting session) operation))
  (unwind-protect
       (handler-case
           (when (%session-await-active-write session)
             (handler-case
                 (subprocess-terminal-signal-foreground
                  (pty-session-terminal session) :sigint)
               (error (condition)
                 (when (and (eq (%with-lock (session) (pty-session-active session))
                                operation)
                            (not (pty-session-closing session)))
                   (pty-session-on-transport-failure session condition)))))
         (error () nil))
    (%with-lock (session)
      (when (eq (%session-interrupting session) operation)
        (setf (%session-interrupting session) nil))
      (eikonal.harness.threads:condition-broadcast (%session-queue session))))
  (when (and (eq (%with-lock (session) (pty-session-active session)) operation)
             (terminal-send-operation-settled-p operation))
    (%release-settled-active session))
  nil)

;;; ---------------------------------------------------------------------------
;;; Startup
;;; ---------------------------------------------------------------------------

(defgeneric pty-session-initialize (session &optional signal)
  (:documentation
   "Bring SESSION to its first prompt, and answer NIL once it is there.

The backend calls this for every session it creates, so it is the seam a test
stubs when it wants to exercise the backend's spawn without a live shell — the
same substitution the original makes by handing its constructor a stand-in whose
`initialize' it observes.  SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that cancels
the startup, or NIL.")
  (:method ((session terminal-backend-session) &optional signal)
    (declare (ignore signal))
    (error 'unimplemented-operation-error
           :object-class (class-name (class-of session))
           :operation 'initialize)))

(defmethod pty-session-initialize ((session local-pty-session) &optional signal)
  "Capture SESSION's startup output through the same readiness contract as a send.

Answers after the shell reaches its first prompt, with MOTD holding what it printed
on the way; signals PTY-STARTUP-EXIT-ERROR or PTY-STARTUP-TIMEOUT-ERROR when it
never does, and the caller's own cancellation reason when that is what happened."
  (%with-lock (session) (setf (pty-session-initializing session) t))
  (unwind-protect
       (let* ((request (list :text "" :submit nil :signal signal))
              (operation (terminal-backend-session-start-send session request)))
         (handler-case
             (let ((result (terminal-send-operation-done operation)))
               (case (terminal-send-result-wait-reason result)
                 (:session-exit (error 'pty-startup-exit-error))
                 (:timeout (error 'pty-startup-timeout-error
                                  :text (bounded-text-buffer-snapshot
                                         (pty-session-scrollback session)))))
               (setf (%session-motd-text session)
                     (terminal-send-result-viewport result)))
           (error (condition)
             (if (and signal (abort-signal-aborted-p signal))
                 (let ((reason (abort-signal-reason signal)))
                   (if (typep reason 'condition) (error reason) (error "~a" reason)))
                 (error condition)))))
    (%with-lock (session) (setf (pty-session-initializing session) nil)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading, signalling, and closing
;;; ---------------------------------------------------------------------------

(defun pty-session-read-page (session request)
  "Answer one bounded, newest-relative page of SESSION's scrollback.

The offset is the caller's own cursor into the retained text, so two readers page
through the same session without consuming each other's output, and the returned
page is bounded in UTF-8 octets by the one-read cap."
  (let* ((snapshot (bounded-text-buffer-snapshot (pty-session-scrollback session)))
         (lines (%split-lines snapshot))
         (total-lines (if (zerop (length snapshot)) 0 (length lines)))
         (offset (terminal-read-request-offset request))
         (count (terminal-read-request-count request)))
    (when (and offset
               (not (and (integerp offset) (not (minusp offset))
                         (safe-integer-p offset))))
      (error 'pty-read-offset-error))
    (when (and count
               (not (and (integerp count) (plusp count) (safe-integer-p count))))
      (error 'pty-read-count-error))
    (let ((offset (or offset 0))
          (count (or count 500))
          (config (pty-session-config session)))
      (if (>= offset total-lines)
          (list :text "" :total-lines total-lines
                :line-begin offset :line-end offset
                :truncated (bounded-text-buffer-truncated-p
                            (pty-session-scrollback session)))
          (let* ((end (- total-lines offset))
                 (start (max 0 (- end count)))
                 (requested (%join-lines (subseq lines start end))))
            (multiple-value-bind (bounded bounded-truncated)
                (utf8-tail requested (terminal-bash-config-max-read-bytes config))
              (let ((returned-lines (if (zerop (length bounded))
                                        0
                                        (length (%split-lines bounded)))))
                (list :text bounded
                      :total-lines total-lines
                      :line-begin offset
                      :line-end (+ offset returned-lines)
                      :truncated (or (bounded-text-buffer-truncated-p
                                      (pty-session-scrollback session))
                                     bounded-truncated)))))))))

(defun %split-lines (text)
  "TEXT's lines, in order.  A trailing newline therefore contributes one empty line."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun %join-lines (lines)
  "LINES joined by single newlines, the inverse of %SPLIT-LINES."
  (if lines
      (with-output-to-string (out)
        (loop for (line . rest) on lines
              do (write-string line out)
                 (when rest (write-char #\Newline out))))
      ""))

(defmethod terminal-backend-session-read ((session local-pty-session) request)
  (pty-session-read-page session request))

(defmethod terminal-backend-session-signal ((session local-pty-session) signal)
  (when (%with-lock (session) (pty-session-closing session))
    (error 'pty-session-closing-error))
  (let ((pgid (subprocess-terminal-signal-foreground (pty-session-terminal session)
                                                     signal)))
    (list :delivered t :target-pgid pgid)))

(defmethod terminal-backend-session-status ((session local-pty-session))
  (%with-lock (session) (pty-session-status session)))

(defmethod terminal-backend-session-close ((session local-pty-session) reason)
  "Idempotently close SESSION, and signal when its cleanup will not finish.

Answers NIL for a session that is already closed.  A failed cleanup leaves the
session published so a later call retries it, which is why the closing mark is
never cleared but the failure is."
  (let ((already (prog1 (%with-lock (session) (%session-close-done session))
                   (%with-lock (session) (setf (pty-session-closing session) t)))))
    (when already
      (let ((failure (%with-lock (session) (%session-close-error session))))
        (if failure (error failure) (return-from terminal-backend-session-close nil))))
    (handler-case
        (progn
          (%session-close-once session reason)
          (%with-lock (session)
            (setf (%session-close-done session) t
                  (%session-close-error session) nil)))
      (error (condition)
        (%with-lock (session)
          (setf (%session-close-done session) nil
                (%session-close-error session) condition))
        (%fail-active session condition)
        (error condition))))
  nil)

(defun %session-close-once (session reason)
  "Tear SESSION down, settle its active send, and report what could not release.

Readiness polling stops but the active operation is retained: teardown settles it
as `session_exit' below, so an in-flight send is never mis-settled as a readiness
outcome during the grace period."
  (%with-lock (session) (setf (pty-session-closing session) t))
  (pty-session-close-emulator session)
  (handler-case (subprocess-terminal-terminate (pty-session-terminal session))
    (error (condition)
      (error 'pty-cleanup-error :reason reason :cause condition)))
  (pty-session-settle-active session :session-exit)
  ;; Quiescence is the active send's terminal outcome, so the watcher that
  ;; publishes it is joined before the failure is re-reported.
  (when (%session-watcher-thread session)
    (eikonal.harness.threads:join-thread (%session-watcher-thread session)
                           :timeout 5 :default nil))
  (let ((failure (%with-lock (session) (pty-session-transport-failure session))))
    (when failure (error failure)))
  nil)
