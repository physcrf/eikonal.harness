;;;; index.lisp --- the model-facing persistent `bash' tool
;;;;
;;;; Port of `shell/tool-bash-persistent/src/index.ts'.  One command at a time
;;;; through an owner-scoped persistent shell: the command is wrapped between two
;;;; private markers, so what the model reads back is the command's own output and
;;;; not the shell's prompt, the echoed input, or the wrapper source.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   A promise is a call, so the owner-scoped shell table has no in-flight slot
;;;;     `persistentShells' keeps a `pending' map of creation PROMISES, a
;;;;     `creating' set to await at disposal, and a `lifecycle' controller that
;;;;     aborts a creation a disposal lands in.  A Common Lisp call cannot be
;;;;     interleaved: TERMINAL-SPAWN either answers a live session or signals, so
;;;;     there is no unpublished creation for a second caller to join and none for
;;;;     a disposal to abort.  What survives is the half that is still observable —
;;;;     the live-id table, the per-owner cleanup effect, and the plugin effect
;;;;     that closes every live shell — and LIFECYCLE stays as the signal fused
;;;;     into a spawn, because a deadline that fires DURING creation still has to
;;;;     reach it.
;;;;   Per-owner serialization is a mutex, not a promise chain
;;;;     `serialized' chains one promise per owner and drops the tail when it
;;;;     drains.  A mutex per owner gives the same mutual exclusion; the one thing
;;;;     it does not reproduce is the order in which two callers that arrive
;;;;     together are admitted, which a promise chain fixes and a mutex leaves to
;;;;     the scheduler.  One agent's calls are serialized either way, which is the
;;;;     contract that matters: a persistent shell has one foreground.
;;;;   Deadlines are seconds, and the timeout sentence rounds them back
;;;;     `deadline(upstream, timeoutMs, code)' and `timeoutOf(...).timeoutMs' are
;;;;     carried in MILLISECONDS upstream.  EIKONAL.HARNESS.UTIL.TIMEOUT's MAKE-DEADLINE takes
;;;;     seconds and its TIMEOUT-REASON carries them, so the millisecond
;;;;     configuration is divided here and the sentence — which upstream rounds
;;;;     back to seconds — reads the reason's own seconds.
;;;;   A marker nonce is a UUID
;;;;     `randomUUID()' is EIKONAL.HARNESS.UTIL.CRYPTO:RANDOM-UUID, which is what the original
;;;;     calls.
;;;;   `ctx.tools.register' names the context explicitly
;;;;     The original relies on Cordis rebinding `this.ctx' to the caller.  A
;;;;     Common Lisp call passes the registering context, which is what makes the
;;;;     tool visible to that scope alone; see TOOL-RUNTIME-REGISTER.
;;;;   The `bash' body validates in its own words
;;;;     `args.command.trim().length === 0' and `exec.agent === undefined' are two
;;;;     bare throws upstream; they are named conditions here, on the pattern the
;;;;     rest of this checkout follows.
;;;;
;;;; This file is the P3 native migration of `shell/tool-bash-persistent'.  The
;;;; command loop, the marker vocabulary, the output formatting, and the tool
;;;; definition are unchanged; the plugin tail is gone.  The terminal registry and
;;;; the tool registry are constructor arguments of the native service, the table's
;;;; cleanup effect is installed by ACTIVATE and kept as a disposer, and the tool
;;;; registration is withdrawn in reverse on DEACTIVATE.  Nothing in the tool body
;;;; resolves a service through `cordis:context-get'.

(in-package #:eikonal.harness.native.tool-bash-persistent)

;;; ---------------------------------------------------------------------------
;;; The marker and message vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +truncated-message+
  (concatenate 'string
               "<response clipped><NOTE>To save on context only part of this file "
               "has been shown to you. You should retry this tool after you have "
               "searched inside the file with `grep -n` in order to find the line "
               "numbers of what you are looking for.</NOTE>")
  "What a clipped command result ends with, verbatim.

Upstream carries a TODO to replace the file-search advice, because arbitrary
command output need not come from a searchable file; the wording is kept.")

(defparameter +lost-prefix-message+
  (concatenate 'string
               "<response clipped><NOTE>The beginning of this command output was "
               "dropped by the terminal scrollback limit. The following text is "
               "the earliest retained output.</NOTE>"
               (string #\Newline))
  "What a result whose beginning was dropped by the scrollback limit begins with.")

(defparameter +shell-reset-message+
  (concatenate 'string
               "The persistent bash shell was reset; the next bash call starts "
               "from the workspace with a fresh current directory and environment.")
  "What a result says when its shell is gone and the next call starts a new one.")

(alexandria:define-constant +timeout-status-marker+ "[Command timed out or OOM]"
  :test #'equalp
  :documentation "Status trailer for a command that never reported an exit code.

A settled command appends `[Command finished with exit code N]' instead; see
RENDER-CAPTURED.  The OOM wording is upstream's own, with its TODO recording that
this signal does not establish an OOM.")

(alexandria:define-constant +timeout-code+ "PERSISTENT_BASH_TIMEOUT"
  :test #'equalp
  :documentation "The deadline's code, which is what classifies a timeout among aborts.")

(alexandria:define-constant +scrollback-page-lines+ 1000
  :test #'equalp
  :documentation "Lines per scrollback page.

One page is enough to find a just-emitted completion marker; the whole scrollback
is assembled only when a command settles or needs partial output.")

(alexandria:define-constant +poll-interval-seconds+ 0.025
  :test #'equalp
  :documentation "How long one execution iteration sleeps between readiness observations.

The original's 25 ms, as seconds, because this port sleeps rather than awaiting a
timer.")

(alexandria:define-constant +tool-name+ "bash"
  :test #'equalp
  :documentation "The model-facing tool name.")

;;; ---------------------------------------------------------------------------
;;; Markers and the wrapped command
;;; ---------------------------------------------------------------------------

(defstruct (command-markers (:constructor %make-command-markers (nonce start end)))
  "One command's private start and end markers, and the nonce they share.

The nonce makes a marker that cannot be forged by the command's own output, and
the two markers differ so the parser can tell the wrapper's start from its end."
  (nonce "" :read-only t :type string)
  (start "" :read-only t :type string)
  (end "" :read-only t :type string))

(defun make-command-markers (&key (nonce (random-uuid)))
  "Fresh markers over NONCE, or over a fresh UUID when none is stated.

NONCE is a parameter so a case can state the exact markers it asserts on."
  (%make-command-markers nonce
                         (format nil "__DSH_PERSISTENT_BASH_START_~a__" nonce)
                         (format nil "__DSH_PERSISTENT_BASH_END_~a:" nonce)))

(defun quote-for-bash (value)
  "VALUE as a bash `$'…'' literal, with the four escapes the original applies.

A backslash, a single quote, a carriage return and a newline each take their
escaped form, so the quoted text survives `printf' and `eval' unchanged."
  (with-output-to-string (out)
    (write-string "$'" out)
    (loop for character across value
          do (case character
               (#\\ (write-string "\\\\" out))
               (#\' (write-string "\\'" out))
               (#\Return (write-string "\\r" out))
               (#\Newline (write-string "\\n" out))
               (t (write-char character out))))
    (write-char #\' out)))

(defun wrap-command (command markers)
  "COMMAND wrapped so its output, and only its output, sits between two markers.

The wrapper stays on one physical line: an interactive bash prints PS2 for
embedded newlines before executing the buffer, which would leak terminal prompts
and marker source text into the model-facing result."
  (format nil "printf '%s\\n' ~a; eval -- ~a; __dsh_persistent_bash_status=$?; printf '%s%s\\n' ~a \"$__dsh_persistent_bash_status\""
          (quote-for-bash (command-markers-start markers))
          (quote-for-bash command)
          (quote-for-bash (command-markers-end markers))))

;;; ---------------------------------------------------------------------------
;;; Reading a captured result
;;; ---------------------------------------------------------------------------

(defstruct (captured-output (:constructor make-captured-output
                               (&key text (incomplete nil) exit-code)))
  "What one command's output was parsed as.

TEXT is the output with the wrapper removed, INCOMPLETE says the start marker was
not retained — so TEXT begins somewhere in the middle — and EXIT-CODE is the
status the wrapper reported, or NIL when it never reported one."
  (text "" :read-only t :type string)
  (incomplete nil :read-only t)
  (exit-code nil :read-only t))

(defun maybe-truncate (content max-output-chars &optional incomplete)
  "CONTENT clipped to MAX-OUTPUT-CHARS characters, with the marker appended.

An INCOMPLETE capture is annotated even when it is short, because its beginning
was dropped by the scrollback bound rather than by this one.

The bound counts characters, where the original counts UTF-16 code units; the two
agree for everything but an astral character, which is one character here and two
code units there."
  (if (and (<= (length content) max-output-chars) (not incomplete))
      content
      (concatenate 'string
                   (if (<= (length content) max-output-chars)
                       content
                       (subseq content 0 max-output-chars))
                   +truncated-message+)))

(defun trim-trailing-newline (text)
  "TEXT without its trailing line endings — the original's `(?:\r?\n)+$'."
  (let ((end (length text)))
    (loop while (and (plusp end) (char= (char text (1- end)) #\Newline))
          do (decf end)
             (when (and (plusp end) (char= (char text (1- end)) #\Return))
               (decf end)))
    (subseq text 0 end)))

(defun %drop-leading-blank-line (text)
  "TEXT without one leading line ending — the original's `replace(/^\r?\n/, \'\')'."
  (cond ((zerop (length text)) text)
        ((char= (char text 0) #\Newline) (subseq text 1))
        ((and (>= (length text) 2)
              (char= (char text 0) #\Return)
              (char= (char text 1) #\Newline))
         (subseq text 2))
        (t text)))

(defun %leading-status (text)
  "The exit code TEXT begins with, or NIL.

The original reads `/^(\\d+)\\r?\\n/': digits are a status only when a line ending
follows them, so a command whose output merely starts with digits is not mistaken
for one that reported."
  (let ((digits (position-if-not #'digit-char-p text)))
    (when (and digits (plusp digits) (< digits (length text)))
      (let ((rest (subseq text digits)))
        (when (or (char= (char rest 0) #\Newline)
                  (and (>= (length rest) 2)
                       (char= (char rest 0) #\Return)
                       (char= (char rest 1) #\Newline)))
          (parse-integer text :end digits))))))

(defun command-output (snapshot marker)
  "SNAPSHOT parsed as MARKER's completed command, or NIL while it is incomplete.

SNAPSHOT is `(:TEXT … :TRUNCATED …)'.  The end marker is searched for from the end,
the status is what follows it, and the start marker is searched for backwards from
there — so a command that printed its own copy of either marker is still parsed
from the wrapper's own pair."
  (let* ((text (getf snapshot :text))
         (end (search (command-markers-end marker) text :from-end t)))
    (when end
      (let* ((end-length (length (command-markers-end marker)))
             (status (%leading-status (subseq text (+ end end-length))))
             (start (search (command-markers-start marker) text
                            :end2 end :from-end t)))
        (when status
          (let* ((start-length (length (command-markers-start marker)))
                 (from (if start (+ start start-length) 0)))
            (make-captured-output
             :text (trim-trailing-newline (%drop-leading-blank-line
                                           (subseq text from end)))
             :incomplete (null start)
             :exit-code status)))))))

(defun partial-output (snapshot marker fallback &optional fallback-truncated)
  "SNAPSHOT parsed as far as it goes, falling back to what the send captured.

FALLBACK is the text the send itself read, which is used when the retained
scrollback no longer holds the start marker; FALLBACK-TRUNCATED says that text had
already been clipped, and the answer is then marked incomplete."
  (let* ((text (getf snapshot :text))
         (start (search (command-markers-start marker) text :from-end t)))
    (if start
        (make-captured-output
         :text (trim-trailing-newline
                (%drop-leading-blank-line
                 (subseq text (+ start (length (command-markers-start marker))))))
         :incomplete nil)
        (let* ((fallback-start (search (command-markers-start marker) fallback
                                       :from-end t))
               (after-start (if fallback-start
                                (%drop-leading-blank-line
                                 (subseq fallback
                                         (+ fallback-start
                                            (length (command-markers-start marker)))))
                                fallback))
               (fallback-end (search (command-markers-end marker) after-start
                                     :from-end t)))
          (make-captured-output
           :text (trim-trailing-newline (if fallback-end
                                            (subseq after-start 0 fallback-end)
                                            after-start))
           :incomplete (or fallback-truncated (null fallback-start))
           :exit-code nil)))))

(defun append-status-marker (content marker)
  "CONTENT with MARKER on its own line, or MARKER alone when there is no content."
  (if marker
      (if (zerop (length content))
          marker
          (concatenate 'string content (string #\Newline) marker))
      content))

(defun render-captured (output max-output-chars)
  "OUTPUT as the model-facing string.

An incomplete capture that retained anything is prefixed with the lost-beginning
note, and a command that reported a status gets the status trailer."
  (let* ((text (captured-output-text output))
         (rendered (maybe-truncate text max-output-chars
                                   (captured-output-incomplete output)))
         (with-prefix (if (and (captured-output-incomplete output) (plusp (length text)))
                          (concatenate 'string +lost-prefix-message+ rendered)
                          rendered))
         (exit-code (captured-output-exit-code output)))
    (append-status-marker
     with-prefix
     (when exit-code
       (format nil "[Command finished with exit code ~d]" exit-code)))))

(defun render-shell-exit-status (content exit-code signal)
  "CONTENT with the shell's own ending appended.

SIGNAL outranks EXIT-CODE, and an ending the session did not report at all is
stated as such rather than guessed."
  (append-status-marker
   content
   (cond (signal (format nil "[shell killed by signal: ~a]" signal))
         (exit-code (format nil "[shell exited: code ~d]" exit-code))
         (t "[shell exited]"))))

(defun %join-lines (parts)
  "PARTS joined by single newlines, with empty parts dropped."
  (format nil "~{~a~^~%~}"
          (remove-if (lambda (part) (zerop (length part))) parts)))

;;; ---------------------------------------------------------------------------
;;; Scrollback paging
;;; ---------------------------------------------------------------------------

(defun next-scrollback-offset (page offset)
  "The offset PAGE hands back that is closer to the newest text, or NIL.

NIL means the page moved nothing, which ends the walk rather than looping on it."
  (unless (or (zerop (length (terminal-read-result-text page)))
              (<= (terminal-read-result-line-end page) offset))
    (terminal-read-result-line-end page)))

(defun retained-scrollback (service owner id &optional latest)
  "Everything SESSION ID retains, oldest first, as `(:TEXT … :TRUNCATED …)'.

LATEST is the page the caller already read, so a caller that needed it for its own
checks does not read it twice."
  (let* ((latest (or latest
                     (terminal-read service owner id
                                    (list :offset 0 :count +scrollback-page-lines+))))
         (pages (let ((text (terminal-read-result-text latest)))
                  (if (plusp (length text)) (list text) '())))
         (offset (terminal-read-result-line-end latest))
         (truncated (terminal-read-result-truncated latest)))
    (loop
      (when (>= offset (terminal-read-result-total-lines latest)) (return))
      (let ((page (terminal-read service owner id
                                 (list :offset offset :count +scrollback-page-lines+))))
        (setf truncated (or truncated (terminal-read-result-truncated page)))
        (when (plusp (length (terminal-read-result-text page)))
          (push (terminal-read-result-text page) pages))
        (let ((next (next-scrollback-offset page offset)))
          (when (or (null next) (>= next (terminal-read-result-total-lines page)))
            (return))
          (setf offset next))))
    (list :text (%join-lines (nreverse pages)) :truncated truncated)))

;;; ---------------------------------------------------------------------------
;;; The owner-scoped shell table
;;; ---------------------------------------------------------------------------

(defclass persistent-shells ()
  ((service :initarg :service :reader persistent-shells-service)
   (config :initarg :config :reader persistent-shells-config)
   (live :initform (make-hash-table :test #'eq) :accessor persistent-shells-live)
   (owner-cleanups :initform (make-hash-table :test #'eq :weakness :key)
                   :accessor %owner-cleanups)
   (queues :initform (make-hash-table :test #'eq :weakness :key)
           :accessor %queues)
   (lifecycle :initform (make-abort-signal)
              :reader persistent-shells-lifecycle)
   (lock :initform (eikonal.harness.threads:make-mutex :name "tool-bash-persistent shells")
         :reader %shells-lock))
  (:documentation
   "One service lifetime's owner-scoped shells and the per-owner serialization over them.

LIVE maps an owner to the id of the shell it currently has; OWNER-CLEANUPS records
which owners already had their own cleanup effect installed, and QUEUES holds the
per-owner mutex the tool body serializes on.  Both tables are weak-keyed, so an
owner nothing else holds is not remembered — the original's `WeakMap'/`WeakSet'
statement, the same one the PTY registry makes of its disposed owners.

LIFECYCLE is fused into every spawn and setup send, so the service's own disposal
reaches a shell that is still being created."))

(defmacro %with-shells-lock ((shells) &body body)
  "Run BODY holding SHELLS's lock.  Callers must not nest this."
  `(eikonal.harness.threads:with-mutex ((%shells-lock ,shells)) ,@body))

(defun make-persistent-shells (service config)
  "Build the table over SERVICE, the terminal registry, and CONFIG.

Answers the table alone: a caller that owns the table's lifetime installs its
teardown with INSTALL-PERSISTENT-SHELLS-CLEANUP, which is what the native
service's ACTIVATE does.  The registry is a constructor argument, so the table
never resolves a sibling service through the context."
  (make-instance 'persistent-shells :service service :config config))

(defun install-persistent-shells-cleanup (ctx shells)
  "Install SHELLS's teardown on CTX's fiber and answer the disposer.

Disposing the fiber aborts a creation in flight and closes every live shell — the
source plugin's own cleanup effect.  The service keeps the returned disposer, so a
native DEACTIVATE withdraws it in the same reverse order the plugin fiber did."
  (cordis:context-effect
   ctx
   (lambda () (lambda () (%dispose-shells shells)))
   "tool-bash-persistent shell cleanup"))

(defun shells-live-id (shells owner)
  "The id of OWNER's live shell, or NIL."
  (%with-shells-lock (shells) (gethash owner (persistent-shells-live shells))))

(defun %forget-shell (shells owner)
  "Drop OWNER's live entry, answering the id it held, or NIL."
  (let ((id (%with-shells-lock (shells)
              (prog1 (gethash owner (persistent-shells-live shells))
                (remhash owner (persistent-shells-live shells))))))
    id))

(defun %dispose-shells (shells)
  "Abort SHELLS' creation, close every live shell, and forget them all.

Best-effort, like the original's `Promise.allSettled' over the in-flight creations
followed by a close of every live id: every shell is attempted, and the table is
cleared whether or not a close succeeded."
  (abort-signal-abort
   (persistent-shells-lifecycle shells)
   (make-condition 'simple-error
                   :format-control "tool-bash-persistent disposed during shell creation"))
  (let ((entries '()))
    (%with-shells-lock (shells)
      (maphash (lambda (owner id) (push (cons owner id) entries))
               (persistent-shells-live shells))
      (clrhash (persistent-shells-live shells)))
    (dolist (entry entries)
      (handler-case
          (shells-close shells (car entry) (cdr entry) "tool-bash-persistent disposed")
        (error () nil)))))

(defun shells-close (shells owner id reason)
  "Close OWNER's shell ID through the registry, if it is still published.

The registry is the authority on whether the session exists: a shell a timeout
already reset, or one another owner's disposal already closed, is not an error
here — it is simply not there to close."
  (when (member id (mapcar #'terminal-session-snapshot-session-id
                           (terminal-list (persistent-shells-service shells) owner))
              :test #'equal)
    (terminal-kill (persistent-shells-service shells) owner id reason))
  nil)

(defun shells-reset (shells owner reason)
  "Forget OWNER's live shell and close it, so the next call starts a new one."
  (let ((id (%forget-shell shells owner)))
    (when id (shells-close shells owner id reason))
    nil))

(defun %ensure-owner-cleanup (shells owner)
  "Install OWNER's cache cleanup on OWNER's own scope, once.

The effect belongs to the owner, not to the service, so an owner that unwinds drops
its cached id even when the service is still loaded."
  (%with-shells-lock (shells)
    (unless (gethash owner (%owner-cleanups shells))
      (setf (gethash owner (%owner-cleanups shells))
            (cordis:context-effect
             (agent-ctx owner)
             (lambda ()
               (lambda ()
                 (remhash owner (persistent-shells-live shells))
                 (remhash owner (%owner-cleanups shells))))
             "tool-bash-persistent owner cache cleanup"))))
  nil)

(defun %create-shell (shells owner signal)
  "Spawn, publish, and initialize one shell for OWNER, answering its id."
  (let* ((config (persistent-shells-config shells))
         (combined (fuse-abort-signals (remove nil
                                               (list signal
                                                     (persistent-shells-lifecycle shells)))))
         (session (agent-session owner))
         (cwd (and session (session-header-cwd (session-header session)))))
    (handler-case
        (let* ((spawned (terminal-spawn (persistent-shells-service shells) owner
                                        (append (list :type (getf config :backend-type))
                                                (when cwd (list :cwd cwd)))
                                        combined))
               (id (terminal-session-snapshot-session-id spawned)))
          (%with-shells-lock (shells)
            (setf (gethash owner (persistent-shells-live shells)) id))
          (%ensure-owner-cleanup shells owner)
          ;; Echo and history-expansion suppression, and nothing else: the prompt
          ;; stays the backend's own, so its prompt-based readiness detection keeps
          ;; working.  `set +H' is what keeps a `!' in a command from being rewritten
          ;; by the shell before the command runs — the original disables it for the
          ;; same reason, and without it a program's own `!` syntax arrives mangled.
          (let ((result (terminal-send-operation-done
                         (terminal-start-send (persistent-shells-service shells) owner id
                                              (list :text "stty -echo; set +H" :submit t
                                                    :signal combined)))))
            (when (or (eq :exited (getf (terminal-send-result-session-status result)
                                        :kind))
                      (eq :timeout (terminal-send-result-wait-reason result)))
              (error 'shell-not-initialized-error
                     :wait-reason (terminal-send-result-wait-reason result)
                     :session-status (terminal-send-result-session-status result)))
            id))
      (error (condition)
        (shells-reset shells owner "persistent bash initialization failed")
        (error condition)))))

(defun shells-get (shells owner signal)
  "OWNER's shell id, creating and initializing one when it has none.

SIGNAL cancels the creation itself; the signal every later send gets is built by
EXECUTE-COMMAND.
Signals SHELL-NOT-INITIALIZED-ERROR when a freshly spawned shell exits or times
out before it accepts its initialization."
  (or (shells-live-id shells owner)
      (%create-shell shells owner signal)))

(defun call-serialized (shells owner thunk)
  "Run THUNK under OWNER's own lock, so one agent's commands never overlap.

Upstream chains promises per owner; the mutex states the same exclusivity."
  (let ((mutex (%with-shells-lock (shells)
                  (or (gethash owner (%queues shells))
                      (setf (gethash owner (%queues shells))
                            (eikonal.harness.threads:make-mutex
                             :name "tool-bash-persistent owner"))))))
    (eikonal.harness.threads:with-mutex (mutex) (funcall thunk))))

;;; ---------------------------------------------------------------------------
;;; One command
;;; ---------------------------------------------------------------------------

(defun %find-session (service owner id)
  "OWNER's published snapshot for ID, or NIL when it is no longer published."
  (find id (terminal-list service owner)
        :key #'terminal-session-snapshot-session-id :test #'equal))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has aborted, the original's `throwIfAborted'."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

(defun respond-to-session-exit (shells owner id status marker fallback
                                fallback-truncated config)
  "The model-facing result for a shell that exited, and its reset.

Status is the session status the exit was observed in; the shell is reset before
the answer is built, so the message that says the next call starts fresh is true
by the time the model reads it."
  (let ((snapshot (retained-scrollback (persistent-shells-service shells) owner id)))
    (shells-reset shells owner "persistent bash shell exited")
    (%join-lines
     (list (render-shell-exit-status
            (render-captured (partial-output snapshot marker fallback fallback-truncated)
                             (getf config :max-output-chars))
            (getf status :exit-code)
            (getf status :signal))
           +shell-reset-message+))))

(defun execute-command (shells owner command config upstream)
  "Run COMMAND once in OWNER's persistent shell and answer what the model reads.

The command is sent wrapped in its markers; the loop then watches the shell until
one of five things is true — the end marker arrived with a status, the shell
exited, the deadline fired, the caller cancelled, or the shell is reading input
with the marker never printed (an `exec', an interrupt, or an interactive child).
Each iteration re-reads the shell's status first, because a fast `exit' can settle
the previous send while its exit event is still in flight."
  (let ((command-deadline (make-deadline upstream
                                        (/ (getf config :timeout-ms) 1000)
                                        +timeout-code+)))
    (unwind-protect
         (let* ((signal (deadline-signal command-deadline))
                (service (persistent-shells-service shells))
                (id (shells-get shells owner signal))
                (marker (make-command-markers))
                (wrapped (wrap-command command marker))
                (first t)
                (fallback "")
                (fallback-truncated nil))
           (loop
             (let ((snapshot (%find-session service owner id)))
               (when (and snapshot
                          (eq :exited (getf (terminal-session-snapshot-status snapshot)
                                            :kind)))
                 (return (respond-to-session-exit
                          shells owner id (terminal-session-snapshot-status snapshot)
                          marker fallback fallback-truncated config))))
             (let* ((operation (handler-case
                                   (terminal-start-send
                                    service owner id
                                    (list :text (if first wrapped "")
                                          :submit first
                                          :signal signal))
                                 (error (condition)
                                   (shells-reset shells owner "persistent bash send failed")
                                   (error condition))))
                    (result (handler-case (terminal-send-operation-done operation)
                              (error (condition)
                                (shells-reset shells owner "persistent bash send failed")
                                (error condition)))))
               (setf first nil)
               (let* ((incremental (terminal-send-operation-read-output operation))
                      (delta (terminal-send-read-delta incremental))
                      (viewport (terminal-send-result-viewport result)))
                 (setf fallback (if (plusp (length delta))
                                    (concatenate 'string fallback delta)
                                    viewport)
                       fallback-truncated (or fallback-truncated
                                              (terminal-send-read-truncated incremental)
                                              (terminal-send-result-truncated result))))
               (let* ((latest (terminal-read service owner id
                                             (list :offset 0 :count
                                                   +scrollback-page-lines+)))
                      (timed-out (timeout-of signal +timeout-code+)))
                 (when timed-out
                   (let ((partial (render-captured
                                   (partial-output (retained-scrollback service owner id latest)
                                                   marker fallback fallback-truncated)
                                   (getf config :max-output-chars))))
                     (shells-reset shells owner "persistent bash command timed out")
                     (return
                      (%join-lines
                       (list (format nil "Your command timed out after ~d seconds or experienced an OOM error. Below is partial output:"
                                     (round (timeout-reason-seconds timed-out)))
                             (append-status-marker partial +timeout-status-marker+)
                             +shell-reset-message+)))))
                 (when (abort-signal-aborted-p signal)
                   (shells-reset shells owner "persistent bash command aborted")
                   (%throw-if-aborted signal))
                 (when (search (command-markers-end marker)
                               (terminal-read-result-text latest))
                   (let ((complete (command-output
                                    (retained-scrollback service owner id latest)
                                    marker)))
                     (when complete
                       (return (render-captured complete
                                                (getf config :max-output-chars))))))
                 (when (eq :exited (getf (terminal-send-result-session-status result)
                                         :kind))
                   (return (respond-to-session-exit
                            shells owner id
                            (terminal-send-result-session-status result)
                            marker fallback fallback-truncated config)))
                 ;; The shell reads stdin again (its prompt, or a foreground
                 ;; child's own read) without having printed the end marker — e.g.
                 ;; `exec', an interrupt, or an interactive child.  Return what was
                 ;; captured instead of spinning until the command deadline.
                 (when (eq :stdin-read (terminal-send-result-wait-reason result))
                   (return (render-captured
                            (partial-output (retained-scrollback service owner id latest)
                                            marker fallback fallback-truncated)
                            (getf config :max-output-chars)))))
               (sleep +poll-interval-seconds+))))
      (deadline-dispose command-deadline))))

;;; ---------------------------------------------------------------------------
;;; The tool
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +command-parameter-description+ "The bash command to run. Relative path is preferred in the command."
  :test #'equalp
  :documentation "What the `command' parameter is described as, verbatim.")

(define-tool persistent-bash
    (:name +tool-name+
     :slots ((shells) (config)))
  ((command string :required t
            :description +command-parameter-description+))
  (let ((command (persistent-bash-args-command args)))
    (when (blank-p command)
      (error 'empty-command-error))
    (let ((owner (execution-agent exec)))
      (unless owner
        (error 'missing-owner-error))
      (let ((signal (execution-signal exec))
            (shells (persistent-bash-tool-shells tool))
            (config (persistent-bash-tool-config tool)))
        (call-serialized
         shells owner
         (lambda ()
           (%throw-if-aborted signal)
           (execute-command shells owner command config signal)))))))

(defun bash-tool-definition (shells config)
  "The registry-ready `bash' definition over SHELLS and CONFIG.

The configuration-dependent description and the output render are constructor
overrides; the static DEFINE-TOOL form owns the args class and the body."
  (tool-definition-plist
   (make-persistent-bash-tool
    :shells shells
    :config config
    :description (getf config :description)
    :parameters (list "command"
                      (list "type" "string" "required" t
                            "description" +command-parameter-description+))
    :output (list :schema (list "type" "string")
                  :render (lambda (args value)
                            (declare (ignore args))
                            (vector (list :type :text :text value))))
    :present-call (lambda (args)
                    (list :card :terminal
                          :title (json-object-field args "command"))))))

(defun register-persistent-bash (ctx services config)
  "Install the shell table and register the `bash' tool through CTX.

CTX is the registration context; SERVICES is the plist of the tool registry and
the terminal registry the composition supplies, so neither the table nor the tool
body looks a service up.  Answers the disposers, in registration order, that
withdraw everything this call started: the table's cleanup effect, then the tool
registration.

The configuration is schema-resolved and its bounds asserted before either
registration, so an unusable setting — or a composition missing a required
service — leaves the tool registry and the shell table untouched.  A failure
between the two registrations withdraws the one that landed, which is what makes
ACTIVATE safe to collect disposers from."
  (dolist (key '(:tools :terminals))
    (unless (getf services key)
      (error "tool-bash-persistent: the ~a service was not supplied" key)))
  (multiple-value-bind (schema-resolved issues) (check-config (or config '()))
    (when issues
      (error 'cordis:validation-error :issues issues))
    ;; The configuration is resolved before the bounds are asserted, so the four
    ;; defaults are part of what gets validated — the original's own order in `apply'.
    (let* ((resolved (resolve-config schema-resolved)))
      (validate-config resolved)
      (let* ((shells (make-persistent-shells (getf services :terminals) resolved))
             (definition (bash-tool-definition shells resolved))
             (cleanup (install-persistent-shells-cleanup ctx shells)))
        (handler-case
            ;; Registration order is the answer's order: the table's cleanup first,
            ;; then the tool registration, so DEACTIVATE's reverse closes the table
            ;; last.
            (list cleanup
                  (tool-runtime-register (getf services :tools) ctx definition))
          (error (condition)
            (funcall cleanup)
            (error condition)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-bash-persistent-inject+
    (list +tool-runtime-service-name+ +terminals-service-name+)
  :test #'equalp
  :documentation "The required services the original plugin declared, in its own order.

A list rather than a vector: the inject resolver reads a list as service names.
The native service takes the instances as constructor arguments; this constant is
the row's dependency spelling, and the hosted rule resolves exactly these two
services from the host.")

(define-service tool-bash-persistent-service
    (:documentation
     "The model-facing persistent `bash' tool and the owner-scoped shell table it
drives.

CONTEXT is the registration context; SERVICES is the plist of the tool registry and
the terminal registry the table and the tool read, so the composition wires the
dependencies instead of the tool looking them up.  ACTIVATE resolves and validates
the configuration, installs the table's cleanup effect, registers the tool, and
keeps every disposer; DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader tool-bash-persistent-service-context)
   (services :initarg :services :reader tool-bash-persistent-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-bash-persistent-service-configuration)
   (disposers :initform '() :accessor tool-bash-persistent-service-disposers)))

(defmethod activate ((service tool-bash-persistent-service))
  "Install the shell table's cleanup and register the `bash' tool.

The configuration is validated first, so a deployment with unusable bounds
registers nothing at all; a failure after the cleanup effect landed is withdrawn by
REGISTER-PERSISTENT-BASH before the error escapes."
  (setf (tool-bash-persistent-service-disposers service)
        (register-persistent-bash (tool-bash-persistent-service-context service)
                                  (tool-bash-persistent-service-services service)
                                  (tool-bash-persistent-service-configuration service)))
  service)

(defmethod deactivate ((service tool-bash-persistent-service))
  "Withdraw the tool registration, then close every shell the table still owns.

A failed ACTIVATE calls this too, so an empty disposer list is harmless."
  (dolist (dispose (reverse (tool-bash-persistent-service-disposers service)))
    (funcall dispose))
  (setf (tool-bash-persistent-service-disposers service) '())
  (values))
