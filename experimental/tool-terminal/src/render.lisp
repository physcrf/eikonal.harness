;;;; render.lisp --- model-facing terminal acknowledgements, bounded in UTF-8
;;;;
;;;; Port of `packages/experimental/tool-terminal/src/render.ts': every
;;;; acknowledgement is capped by a UTF-8 byte budget with a truncation marker,
;;;; and the cuts never split a character.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The retainer is EIKONAL.HARNESS.UTIL.OUTPUT-RETENTION's
;;;;     `TextRetainer' is this port's text retainer; its strategy is
;;;;     `(:kind :head|:tail :max-bytes N)' and its answer carries the text.
;;;;   A rendered result is a keyword plist
;;;;     `RenderedSpawnResult' and the rest are plists here, because the tool's
;;;;     shapes are the caller's business and this module only renders strings.

(in-package #:eikonal.harness.experimental.tool-terminal)

(defparameter +truncated-marker+ (format nil "~%[output truncated]")
  "The marker a bounded acknowledgement appends or prepends.")

(defun byte-length (text)
  "TEXT's length in UTF-8 octets."
  (length (string-to-octets text)))

(defun retain-text (text max-bytes kind)
  "TEXT bounded to MAX-BYTES by KIND (`:head' or `:tail'), cut at a character boundary."
  (let ((retainer (make-text-retainer (list :kind kind :max-bytes max-bytes))))
    (text-retainer-push retainer text)
    (retained-text-text (text-retainer-finish retainer))))

(defun %fit-with-suffix (content suffix max-bytes)
  (let ((fixed (byte-length suffix)))
    (if (>= fixed max-bytes)
        (retain-text suffix max-bytes :tail)
        (concatenate 'string (retain-text content (- max-bytes fixed) :tail) suffix))))

(defun %fit-with-prefix (prefix content max-bytes)
  (let* ((fixed (concatenate 'string prefix +truncated-marker+))
         (fixed-bytes (byte-length fixed)))
    (if (>= fixed-bytes max-bytes)
        (retain-text fixed max-bytes :head)
        (concatenate 'string prefix (retain-text content (- max-bytes fixed-bytes) :tail)
                     +truncated-marker+))))

(defun %bound-body-with-suffix (content metadata upstream-truncated max-bytes)
  (let ((suffix (concatenate 'string metadata
                             (when upstream-truncated +truncated-marker+)))
        (complete (concatenate 'string content metadata
                               (when upstream-truncated +truncated-marker+))))
    (if (<= (byte-length complete) max-bytes)
        complete
        (%fit-with-suffix content (concatenate 'string metadata +truncated-marker+)
                          max-bytes))))

(defun bound-terminal-text (text max-bytes)
  "Bound one complete terminal acknowledgement while preserving UTF-8 cuts."
  (if (<= (byte-length text) max-bytes)
      text
      (let ((marker-bytes (byte-length +truncated-marker+)))
        (if (>= marker-bytes max-bytes)
            (retain-text +truncated-marker+ max-bytes :tail)
            (concatenate 'string
                         (retain-text text (- max-bytes marker-bytes) :head)
                         +truncated-marker+)))))

(defun %status-text (status)
  "STATUS's kind as the model hears it: `running', or the exit code and signal."
  (if (eq (getf status :kind) :running)
      "running"
      (format nil "exited code=~a signal=~a"
              (or (getf status :exit-code) "null")
              (or (getf status :signal) "null"))))

(defun render-spawn (result max-bytes)
  "Render one created session and its bounded MOTD.

RESULT is `(:session-id … [:name …] :type … :motd …)'."
  (let* ((label (if (getf result :name)
                    (format nil "~a (~a)" (getf result :session-id) (getf result :name))
                    (getf result :session-id)))
         (prefix (format nil "started terminal session ~a [type: ~a]~%" label
                         (getf result :type)))
         (motd (let ((motd (getf result :motd)))
                 (if (and motd (plusp (length motd))) motd "(no startup output)"))))
    (let ((complete (concatenate 'string prefix motd)))
      (if (<= (byte-length complete) max-bytes)
          complete
          (%fit-with-prefix prefix motd max-bytes)))))

(defun render-send (result max-bytes)
  "Render one settled interactive send.

RESULT is `(:viewport … :session-status (:kind … [:exit-code …] [:signal …])
:wait-reason … :truncated …)'."
  (let* ((output (let ((viewport (getf result :viewport)))
                   (if (and viewport (plusp (length viewport))) viewport "(no new output)")))
         (metadata (format nil "~%[wait: ~a]~%[session: ~a]"
                           (getf result :wait-reason)
                           (%status-text (getf result :session-status)))))
    (%bound-body-with-suffix output metadata (getf result :truncated) max-bytes)))

(defun render-send-read (read)
  "Render one incremental background operation read.

READ is `(:delta … :truncated …)'; answers the delta plus its upstream truncation
marker."
  (let* ((delta (getf read :delta))
         (separator (if (or (zerop (length delta))
                            (char= (char delta (1- (length delta))) #\Newline))
                        ""
                        (string #\Newline))))
    (concatenate 'string delta
                 (when (getf read :truncated)
                   (concatenate 'string separator "[output truncated]")))))

(defun render-read (result max-bytes)
  "Render one bounded historical page.

RESULT is `(:text … :total-lines … :line-begin … :line-end … :truncated …)'."
  (let* ((output (let ((text (getf result :text)))
                   (if (and text (plusp (length text))) text "(no retained output)")))
         (metadata (format nil "~%[lines: ~a-~a of ~a]"
                           (getf result :line-begin) (getf result :line-end)
                           (getf result :total-lines))))
    (%bound-body-with-suffix output metadata (getf result :truncated) max-bytes)))

(defun render-list (sessions max-bytes)
  "Render owner-visible live sessions: one line per session, or the empty marker."
  (if (null sessions)
      "(no terminal sessions)"
      (let ((text (format nil "~{~a~^~%~}"
                          (loop for session across (coerce sessions 'vector)
                                collect (format nil "~a~a [~a] ~a~a"
                                                (getf session :session-id)
                                                (if (getf session :name)
                                                    (format nil " (~a)" (getf session :name))
                                                    "")
                                                (getf session :type)
                                                (%status-text (getf session :status))
                                                (if (getf session :pid)
                                                    (format nil " pid=~a" (getf session :pid))
                                                    ""))))))
        (%bound-body-with-suffix text "" nil max-bytes))))
