;;;; schemas.lisp --- the helper protocol's wire validation
;;;;
;;;; Port of `packages/ssh/ssh/src/schemas.ts' (the shapes a request and an observation must have)
;;;; and `outputSnapshotFrameLimit'.  The helper runs on the remote machine and its replies cross a
;;;; process boundary, so every member is validated before it reaches a provider.
;;;;
;;;; Differences from the original:
;;;;   Shapes are string-keyed plists
;;;;     They are JSON, so `JSON-OBJECT-FIELD' reads them.  A validated value is the same plist with
;;;;     only the members the schema accepts.
;;;;   A violation is a condition
;;;;     `SSH-VALIDATION-ERROR' carries a message naming the member, which is what the original's
;;;;     zod issues are summarized as.

(in-package #:eikonal.harness.native.ssh)

(alexandria:define-constant +ssh-protocol-version+ 2
  :test #'equalp
  :documentation "The helper protocol version a handshake must state.")

(define-condition ssh-validation-error (error)
  ((message-text :initarg :message-text :reader ssh-validation-error-message))
  (:report (lambda (condition stream)
             (write-string (ssh-validation-error-message condition) stream))))

(defun %fail (format-control &rest arguments)
  (error 'ssh-validation-error
         :message-text (apply #'format nil format-control arguments)))

(defun %has-member-p (object name)
  (and (member name (loop for (key nil) on object by #'cddr collect key) :test #'equal) t))

(defun remote-path-p (value)
  "Whether VALUE is a non-empty absolute POSIX path without a NUL.

The spelling is preserved: the remote helper owns canonicalization, and rewriting a path here would
change which file a request names."
  (and (stringp value)
       (plusp (length value))
       (char= (char value 0) #\/)
       (not (find #\Null value))))

(defun %remote-path (name value)
  (unless (remote-path-p value)
    (%fail "~a must be an absolute POSIX path" name))
  value)

(defun sha256-hex-p (value)
  "Whether VALUE is a lowercase SHA-256 hex digest."
  (and (stringp value)
       (= (length value) 64)
       ;; `digit-char-p' with a radix accepts `A'-`F' too, so the letter range is checked by
       ;; code point: only the lowercase hex letters count.
       (every (lambda (character)
                (let ((code (char-code character)))
                  (or (<= #x30 code #x39) (<= #x61 code #x66))))
              value)))

;;; ---------------------------------------------------------------------------
;;; A spawn request
;;; ---------------------------------------------------------------------------

(defun %argv (value)
  (unless (and (vectorp value) (not (stringp value)) (plusp (length value)))
    (%fail "spawn argv must be a non-empty array of strings"))
  (let ((argv (coerce value 'list)))
    (dolist (argument argv)
      (unless (and (stringp argument) (not (find #\Null argument)))
        (%fail "spawn argv entries must be strings without NUL")))
    argv))

(defun %environment (value)
  "VALUE as an alist of name → string or NIL (a tombstone), or NIL."
  (cond
    ((null value) nil)
    ((not (eikonal.harness.util.json:json-object-p value)) (%fail "spawn env must be an object"))
    (t (loop for (name unset) on value by #'cddr
             do (unless (stringp name)
                  (%fail "spawn env names must be strings"))
                (unless (or (null unset) (stringp unset))
                  (%fail "spawn env values must be strings or null"))
             collect (cons name unset)))))

(defun %stdio (value)
  "VALUE validated as the stdio selection."
  (unless (eikonal.harness.util.json:json-object-p value)
    (%fail "spawn stdio must be an object"))
  (dolist (name '("stdin" "stdout" "stderr"))
    (unless (%has-member-p value name)
      (%fail "spawn stdio ~a is required" name)))
  (let ((stdin (eikonal.harness.util.json:json-object-field value "stdin"))
        (stdout (eikonal.harness.util.json:json-object-field value "stdout"))
        (stderr (eikonal.harness.util.json:json-object-field value "stderr")))
    (unless (or (equal stdin "ignore") (equal stdin "pipe")
                (and (eikonal.harness.util.json:json-object-p stdin) (stringp (eikonal.harness.util.json:json-object-field stdin "data"))
                     (%has-member-p stdin "data")
                     (= (length stdin) 2)))
      (%fail "spawn stdio stdin must be ignore, pipe, or {data}"))
    (dolist (pair (list (cons "stdout" stdout) (cons "stderr" stderr)))
      (let ((mode (cdr pair)))
        (unless (or (equal mode "pipe") (equal mode "inherit") (eikonal.harness.util.json:json-object-p mode))
          (%fail "spawn stdio ~a must be pipe, inherit, or a collection" (car pair)))
        (when (eikonal.harness.util.json:json-object-p mode)
          (let ((max-bytes (eikonal.harness.util.json:json-object-field mode "maxBytes")))
            (unless (and (integerp max-bytes) (plusp max-bytes))
              (%fail "spawn stdio ~a maxBytes must be a positive integer" (car pair)))))))
    (list :stdin stdin :stdout stdout :stderr stderr)))

(defun %terminal (value)
  "VALUE validated as a terminal selection."
  (unless (eikonal.harness.util.json:json-object-p value)
    (%fail "spawn terminal must be an object"))
  (let ((terminal-type (eikonal.harness.util.json:json-object-field value "terminalType"))
        (rows (eikonal.harness.util.json:json-object-field value "rows"))
        (cols (eikonal.harness.util.json:json-object-field value "cols")))
    (unless (and (stringp terminal-type) (plusp (length terminal-type)))
      (%fail "spawn terminal terminalType must be a non-empty string"))
    (dolist (pair (list (cons "rows" rows) (cons "cols" cols)))
      (unless (and (integerp (cdr pair)) (plusp (cdr pair)))
        (%fail "spawn terminal ~a must be a positive integer" (car pair))))
    (list :terminal-type terminal-type :rows rows :cols cols)))

(defun validate-spawn (spec)
  "SPEC validated as one spawn request, answering the members it accepts.

A request selects **exactly one** of ordinary stdio or a terminal: a program cannot run both ways,
and accepting both would make the request's meaning depend on which provider reads it first."
  (unless (eikonal.harness.util.json:json-object-p spec)
    (%fail "spawn must be an object"))
  (let* ((argv (%argv (eikonal.harness.util.json:json-object-field spec "argv")))
         (cwd (%remote-path "spawn cwd" (eikonal.harness.util.json:json-object-field spec "cwd")))
         (grace (eikonal.harness.util.json:json-object-field spec "graceMs"))
         (stdio-p (%has-member-p spec "stdio"))
         (terminal-p (%has-member-p spec "terminal")))
    (unless (and (integerp grace) (plusp grace) (<= grace 2147483647))
      (%fail "spawn graceMs must be a positive integer within the timer range"))
    (when (eq stdio-p terminal-p)
      (%fail "select ordinary or terminal execution"))
    (append (list :argv argv :cwd cwd :grace-ms grace)
            (when (%has-member-p spec "env")
              (list :env (%environment (eikonal.harness.util.json:json-object-field spec "env"))))
            (if stdio-p
                (list :stdio (%stdio (eikonal.harness.util.json:json-object-field spec "stdio")))
                (list :terminal (%terminal (eikonal.harness.util.json:json-object-field spec "terminal")))))))

;;; ---------------------------------------------------------------------------
;;; Handshake and observations
;;;

(defun validate-hello (hello)
  "HELLO validated as the helper's handshake."
  (unless (eikonal.harness.util.json:json-object-p hello)
    (%fail "hello must be an object"))
  (let ((protocol (eikonal.harness.util.json:json-object-field hello "protocol"))
        (hash (eikonal.harness.util.json:json-object-field hello "hash"))
        (kind (eikonal.harness.util.json:json-object-field hello "kind"))
        (platform (eikonal.harness.util.json:json-object-field hello "platform"))
        (node-version (eikonal.harness.util.json:json-object-field hello "nodeVersion")))
    (unless (eql protocol +ssh-protocol-version+)
      (%fail "hello protocol must be ~a" +ssh-protocol-version+))
    (unless (sha256-hex-p hash)
      (%fail "hello hash must be a lowercase sha256 digest"))
    (unless (member kind '("node-script" "executable") :test #'equal)
      (%fail "hello kind must be node-script or executable"))
    (unless (member platform '("linux" "darwin") :test #'equal)
      (%fail "hello platform must be linux or darwin"))
    (unless (stringp node-version)
      (%fail "hello nodeVersion must be a string"))
    (list :protocol protocol :hash hash :kind kind :platform platform
          :node-version node-version
          :executable (%remote-path "hello executable"
                                    (eikonal.harness.util.json:json-object-field hello "executable"))
          :root (%remote-path "hello root" (eikonal.harness.util.json:json-object-field hello "root"))
          :workspace (%remote-path "hello workspace"
                                   (eikonal.harness.util.json:json-object-field hello "workspace")))))

(defun validate-stream-endpoint (endpoint)
  "ENDPOINT validated as one prepared stream's socket and capability."
  (unless (eikonal.harness.util.json:json-object-p endpoint)
    (%fail "stream endpoint must be an object"))
  (let ((capability (eikonal.harness.util.json:json-object-field endpoint "capability")))
    (unless (sha256-hex-p capability)
      (%fail "stream endpoint capability must be a lowercase sha256 digest"))
    (list :path (%remote-path "stream endpoint path"
                              (eikonal.harness.util.json:json-object-field endpoint "path"))
          :capability capability)))

(defun validate-outcome (outcome)
  "OUTCOME validated as direct exit facts.

An exit code and a signal are both nullable: a process killed by a signal has no code, and one that
exited normally has no signal."
  (unless (eikonal.harness.util.json:json-object-p outcome)
    (%fail "outcome must be an object"))
  (let ((code (eikonal.harness.util.json:json-object-field outcome "exitCode"))
        (signal (eikonal.harness.util.json:json-object-field outcome "signal")))
    (unless (or (null code) (integerp code))
      (%fail "outcome exitCode must be an integer or null"))
    (unless (or (null signal) (stringp signal))
      (%fail "outcome signal must be a string or null"))
    (list :exit-code code :signal signal)))

(defun validate-output-snapshot (snapshot)
  "SNAPSHOT validated as a bounded raw tail in whole-stream coordinates."
  (unless (eikonal.harness.util.json:json-object-p snapshot)
    (%fail "output snapshot must be an object"))
  (let ((tail (eikonal.harness.util.json:json-object-field snapshot "tail"))
        (total (eikonal.harness.util.json:json-object-field snapshot "totalBytes")))
    (unless (stringp tail)
      (%fail "output snapshot tail must be base64 text"))
    (unless (and (integerp total) (not (minusp total)))
      (%fail "output snapshot totalBytes must be a non-negative integer"))
    (list :tail tail :total-bytes total)))

(defun output-snapshot-frame-limit (max-bytes)
  "The frame limit a retained tail may use, capped by the protocol ceiling.

Base64 costs four thirds of the raw bytes and the RPC envelope adds its own overhead; the doubled
budget plus a kilobyte covers both without ever exceeding 64 MiB."
  (min (* 64 1024 1024) (+ (* max-bytes 2) 1024)))
