;;;; format.lisp --- the marker vocabulary, the wrapper, and the model-facing text
;;;;
;;;; The upstream spec states most of this through the tool body, because its only
;;;; way to see a command's output is to run one.  These functions are pure here,
;;;; so each of them is stated directly: what the markers are, what the wrapper
;;;; looks like, how a completed command is parsed out of the scrollback, and what
;;;; the model actually reads in each of the four endings.

(in-package #:eikonal.harness.native.tool-bash-persistent/tests)

(in-suite tool-bash-persistent-suite)

(defun markers (&optional (nonce "NONCE"))
  "Markers over a stated nonce, so a case can spell the exact strings."
  (make-command-markers :nonce nonce))

(defun snapshot (text &optional truncated)
  "A retained-scrollback record, spelled the way the parser reads one."
  (list :text text :truncated truncated))

;;; ---------------------------------------------------------------------------
;;; Markers, quoting, and the wrapper
;;; ---------------------------------------------------------------------------

(test markers-carry-a-start-and-an-end-over-one-nonce
  (let ((markers (markers "abcd")))
    (is (string= "abcd" (command-markers-nonce markers)))
    (is (string= "__DSH_PERSISTENT_BASH_START_abcd__" (command-markers-start markers)))
    (is (string= "__DSH_PERSISTENT_BASH_END_abcd:" (command-markers-end markers)))
    ;; A fresh set shares no nonce with another.
    (is (not (string= (command-markers-nonce (make-command-markers))
                      (command-markers-nonce (make-command-markers)))))))

(test quote-for-bash-escapes-a-backslash-a-quote-and-the-two-line-endings
  (is (string= "$'plain'" (quote-for-bash "plain")))
  (is (string= "$'a\\\\b'" (quote-for-bash "a\\b")))
  (is (string= "$'it\\'s'" (quote-for-bash "it's")))
  (is (string= "$'a\\rb'" (quote-for-bash (format nil "a~cb" #\Return))))
  (is (string= "$'a\\nb'" (quote-for-bash (format nil "a~cb" #\Newline)))))

(test wrap-command-keeps-the-wrapper-on-one-physical-line
  ;; An interactive bash prints PS2 for embedded newlines before executing the
  ;; buffer, which would leak prompts and marker source into the model-facing text.
  (let* ((markers (markers))
         (wrapped (wrap-command (format nil "echo hi~%~%ls") markers)))
    (is (null (find #\Newline wrapped)))
    (is (not (null (search (command-markers-start markers) wrapped))))
    (is (not (null (search (command-markers-end markers) wrapped))))
    (is (not (null (search "__dsh_persistent_bash_status" wrapped))))
    (is (not (null (search (quote-for-bash (format nil "echo hi~%~%ls")) wrapped))))))

(test trim-trailing-newline-removes-a-run-of-line-endings-only
  (is (string= "out" (trim-trailing-newline (format nil "out~%"))))
  (is (string= "out" (trim-trailing-newline (format nil "out~c~c" #\Return #\Newline))))
  (is (string= "out" (trim-trailing-newline (format nil "out~%~%~c~c" #\Return #\Newline))))
  ;; A carriage return that is not part of a line ending is content.
  (is (string= (format nil "out~c" #\Return)
               (trim-trailing-newline (format nil "out~c" #\Return)))))

;;; ---------------------------------------------------------------------------
;;; Clipping
;;; ---------------------------------------------------------------------------

(test maybe-truncate-passes-a-short-result-through
  (is (string= "out" (maybe-truncate "out" 10)))
  (is (string= "0123456789" (maybe-truncate "0123456789" 10))))

(test maybe-truncate-clips-and-annotates-a-long-or-incomplete-result
  (is (string= (concatenate 'string "01234" +truncated-message+)
               (maybe-truncate "0123456789" 5)))
  ;; A short but incomplete result is annotated too: its beginning was dropped by
  ;; the scrollback bound rather than by this one.
  (is (string= (concatenate 'string "out" +truncated-message+)
               (maybe-truncate "out" 10 t))))

;;; ---------------------------------------------------------------------------
;;; Parsing a settled command
;;; ---------------------------------------------------------------------------

(test command-output-reads-the-body-and-the-status
  (let* ((markers (markers))
         (text (format nil "~a~%hello~%~a0~%"
                       (command-markers-start markers)
                       (command-markers-end markers)))
         (output (command-output (snapshot text) markers)))
    (is (not (null output)))
    (is (string= "hello" (captured-output-text output)))
    (is (null (captured-output-incomplete output)))
    (is (zerop (captured-output-exit-code output)))))

(test command-output-waits-for-both-the-end-marker-and-its-status
  (let* ((markers (markers))
         (start (command-markers-start markers))
         (end (command-markers-end markers)))
    ;; No end marker yet.
    (is (null (command-output (snapshot (format nil "~a~%hello~%" start)) markers)))
    ;; An end marker whose status has not arrived: the shell prints the marker and
    ;; the status in one write, so a partial read must not be parsed.
    (is (null (command-output (snapshot (format nil "~a~%hello~%~a" start end)) markers)))
    ;; A status that is not a number is not a status.
    (is (null (command-output (snapshot (format nil "~a~%hello~%~anope~%" start end))
                              markers)))))

(test command-output-marks-a-result-whose-beginning-was-dropped
  (let* ((markers (markers))
         (text (format nil "hello~%~a1~%" (command-markers-end markers)))
         (output (command-output (snapshot text t) markers)))
    (is (not (null output)))
    (is (string= "hello" (captured-output-text output)))
    (is (not (null (captured-output-incomplete output))))
    (is (= 1 (captured-output-exit-code output)))))

(test command-output-is-not-fooled-by-output-that-starts-with-digits
  ;; The status is what follows the END marker, so a command that echoes digits
  ;; first keeps them as its own output.
  (let* ((markers (markers))
         (text (format nil "~a~%42 is the answer~%~a0~%"
                       (command-markers-start markers)
                       (command-markers-end markers)))
         (output (command-output (snapshot text) markers)))
    (is (string= "42 is the answer" (captured-output-text output)))
    (is (zerop (captured-output-exit-code output)))))

;;; ---------------------------------------------------------------------------
;;; Parsing a command that never settled
;;; ---------------------------------------------------------------------------

(test partial-output-reads-forward-from-the-start-marker
  (let* ((markers (markers))
         (text (format nil "~a~%part one~%part two~%" (command-markers-start markers)))
         (output (partial-output (snapshot text) markers "" nil)))
    (is (string= (format nil "part one~%part two") (captured-output-text output)))
    (is (null (captured-output-incomplete output)))
    (is (null (captured-output-exit-code output)))))

(test partial-output-falls-back-to-what-the-send-itself-captured
  (let* ((markers (markers))
         (fallback (format nil "~a~%from the send~%" (command-markers-start markers)))
         (output (partial-output (snapshot "nothing retained") markers fallback nil)))
    (is (string= "from the send" (captured-output-text output)))
    (is (null (captured-output-incomplete output))))
  ;; A fallback that never held the start marker is incomplete whether or not it
  ;; was itself clipped.
  (let* ((markers (markers))
         (output (partial-output (snapshot "nothing retained") markers "tail only" t)))
    (is (string= "tail only" (captured-output-text output)))
    (is (not (null (captured-output-incomplete output))))))

;;; ---------------------------------------------------------------------------
;;; What the model reads
;;; ---------------------------------------------------------------------------

(test render-captured-appends-the-exit-code-including-zero
  (is (string= (format nil "hi~%[Command finished with exit code 0]")
               (render-captured (make-captured-output :text "hi" :exit-code 0) 10)))
  (is (string= (format nil "hi~%[Command finished with exit code 3]")
               (render-captured (make-captured-output :text "hi" :exit-code 3) 10))))

(test render-captured-prefixes-the-lost-beginning-note
  ;; An incomplete capture always carries the clipped marker too: the note says the
  ;; beginning is gone, the marker says something else may be.
  (is (string= (concatenate 'string +lost-prefix-message+ "tail" +truncated-message+)
               (render-captured (make-captured-output :text "tail" :incomplete t) 10)))
  ;; Nothing retained and nothing to prefix: the model reads the note about the
  ;; dropped beginning only when there is a beginning to have been dropped.
  (is (string= +truncated-message+
               (render-captured (make-captured-output :text "" :incomplete t) 10)))
  (is (string= (concatenate 'string +lost-prefix-message+ "hi" +truncated-message+)
               (render-captured (make-captured-output :text "hi" :incomplete t) 10))))

(test render-shell-exit-status-states-whichever-of-the-three-endings-happened
  (is (string= (format nil "out~%[shell exited: code 7]")
               (render-shell-exit-status "out" 7 nil)))
  (is (string= (format nil "out~%[shell killed by signal: SIGTERM]")
               (render-shell-exit-status "out" nil :sigterm)))
  (is (string= (format nil "out~%[shell exited]")
               (render-shell-exit-status "out" nil nil)))
  ;; An empty body leaves the ending alone on the line.
  (is (string= "[shell exited]" (render-shell-exit-status "" nil nil))))

(test append-status-marker-leaves-content-alone-without-a-marker
  (is (string= "out" (append-status-marker "out" nil)))
  (is (string= "marker" (append-status-marker "" "marker")))
  (is (string= (format nil "out~%marker") (append-status-marker "out" "marker"))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test blank-p-reads-whitespace-and-non-strings-alike
  (is (not (null (blank-p nil))))
  (is (not (null (blank-p ""))))
  (is (not (null (blank-p "   "))))
  (is (not (null (blank-p (format nil " ~c~c " #\Tab #\Newline)))))
  (is (not (null (blank-p 5))))
  (is (null (blank-p "x"))))

(test safe-integers-are-bounded-like-the-originals
  (is (safe-integer-p 1))
  (is (safe-integer-p (1- (ash 1 53))))
  (is (not (safe-integer-p (ash 1 53))))
  (is (not (safe-integer-p 1.5))))

(test the-schema-materializes-every-default
  (let ((config (schema-resolved)))
    (is (string= "shell" (tool-bash-persistent-config-backend-type config)))
    (is (= 5000 (tool-bash-persistent-config-timeout-ms config)))
    (is (= 200 (tool-bash-persistent-config-max-output-chars config)))))

(test validate-config-refuses-every-member-that-composes-wrong
  (is (signalled-with "backendType must be non-empty"
                      (lambda () (validate-config (resolved :backend-type " ")))))
  (is (signalled-with "timeout-ms must be a positive safe integer"
                      (lambda () (validate-config (resolved :timeout-ms 0)))))
  (is (signalled-with "max-output-chars must be a positive safe integer"
                      (lambda () (validate-config (resolved :max-output-chars -1)))))
  (is (signalled-with "description must be non-empty"
                      (lambda () (validate-config (resolved :description " ")))))
  (let ((condition (signalled-condition (lambda () (validate-config
                                                    (resolved :timeout-ms 1.5))))))
    (is (typep condition 'invalid-config-number-error))
    (is (eq :timeout-ms (invalid-config-number-error-name condition))))
  (is (not (null (validate-config (resolved))))))
