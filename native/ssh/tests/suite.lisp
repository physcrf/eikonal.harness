;;;; suite.lisp --- the helper protocol's shapes

(in-package #:eikonal.harness.native.ssh/tests)

(def-suite ssh-suite :description "The SSH helper protocol's wire validation.")

(in-suite ssh-suite)

(defparameter +hash+ (make-string 64 :initial-element #\a))
(defparameter +snapshot+ (list "tail" "AAAA" "totalBytes" 4))

(defun spawn (&rest overrides)
  (append overrides
          (unless (member "argv" overrides :test #'equal)
            (list "argv" (vector "bash")))
          (unless (member "cwd" overrides :test #'equal)
            (list "cwd" "/home/u"))
          (unless (member "graceMs" overrides :test #'equal)
            (list "graceMs" 2000))
          (unless (or (member "stdio" overrides :test #'equal)
                      (member "terminal" overrides :test #'equal))
            (list "stdio" (list "stdin" "ignore" "stdout" "pipe" "stderr" "inherit")))))

;;; ---------------------------------------------------------------------------
;;; Paths and digests
;;;

(test a-remote-path-is-absolute-and-nul-free
  (is (remote-path-p "/home/u/a"))
  (is (not (remote-path-p "relative")))
  (is (not (remote-path-p "")))
  (is (not (remote-path-p (format nil "/a~cb" #\Null)))))

(test a-digest-is-lowercase-hex
  (is (sha256-hex-p +hash+))
  (is (not (sha256-hex-p (make-string 64 :initial-element #\A))))
  (is (not (sha256-hex-p (make-string 63 :initial-element #\a)))))

;;; ---------------------------------------------------------------------------
;;; Spawn
;;;

(test an-ordinary-spawn-request-is-accepted
  (let ((validated (validate-spawn (spawn))))
    (is (equal '("bash") (getf validated :argv)))
    (is (equal "/home/u" (getf validated :cwd)))
    (is (= 2000 (getf validated :grace-ms)))
    (is (getf validated :stdio))
    (is (null (getf validated :terminal)))))

(test a-terminal-spawn-request-is-accepted
  (let ((validated (validate-spawn (append (list "argv" (vector "bash") "cwd" "/w" "graceMs" 1000)
                                          (list "terminal" (list "terminalType" "xterm"
                                                                 "rows" 24 "cols" 80))))))
    (is (equal 24 (getf (getf validated :terminal) :rows)))))

(test the-stdio-or-terminal-choice-is-exclusive
  ;; Neither: refused.
  (is (search "select ordinary or terminal execution"
              (refusal-of (lambda ()
                            (validate-spawn (list "argv" (vector "bash") "cwd" "/w"
                                                  "graceMs" 10))))))
  ;; Both: refused too.
  (is (search "select ordinary or terminal execution"
              (refusal-of (lambda ()
                            (validate-spawn (append (spawn)
                                                    (list "terminal" (list "terminalType" "x"
                                                                           "rows" 1 "cols" 1)))))))))

(test malformed-spawn-members-are-refused
  (is (refusal-of (lambda () (validate-spawn (spawn "argv" (vector))))))
  (is (refusal-of (lambda () (validate-spawn (spawn "cwd" "relative")))))
  (is (refusal-of (lambda () (validate-spawn (spawn "graceMs" 0)))))
  (is (refusal-of (lambda () (validate-spawn (spawn "graceMs" 3000000000)))))
  ;; A NUL in an argument is refused, and so is a non-string one.
  (is (refusal-of (lambda () (validate-spawn (spawn "argv" (vector "a" (format nil "b~cc" #\Null)))))))
  (is (refusal-of (lambda () (validate-spawn (spawn "argv" (vector 1))))))
  ;; An unknown stdin mode and a collection without maxBytes are refused.
  (is (refusal-of (lambda () (validate-spawn (spawn "stdio" (list "stdin" "wat" "stdout" "pipe"
                                                                  "stderr" "pipe"))))))
  (is (refusal-of (lambda () (validate-spawn (spawn "stdio" (list "stdin" "ignore" "stdout" (list)
                                                                  "stderr" "pipe")))))))

(test the-environment-keeps-a-tombstone
  (let ((validated (validate-spawn (spawn "env" (list "PATH" "/bin" "UNSET" nil)))))
    (is (equal '(("PATH" . "/bin") ("UNSET")) (getf validated :env))))
  ;; A non-string value that is not null is refused.
  (is (refusal-of (lambda () (validate-spawn (spawn "env" (list "X" 1)))))))

;;; ---------------------------------------------------------------------------
;;; Handshake and observations
;;;

(test the-handshake-binds-a-protocol-and-a-digest
  (let ((validated (validate-hello (list "protocol" 2 "hash" +hash+
                                         "kind" "node-script" "platform" "linux"
                                         "nodeVersion" "22" "executable" "/usr/bin/node"
                                         "root" "/srv/dsh" "workspace" "/srv/dsh/ws"))))
    (is (= 2 (getf validated :protocol)))
    (is (equal "/srv/dsh/ws" (getf validated :workspace))))
  ;; Wrong protocol, digest, kind, platform, and a relative path are each refused.
  (flet ((hello (&rest overrides)
           (append overrides (list "protocol" 2 "hash" +hash+ "kind" "node-script"
                                   "platform" "linux" "nodeVersion" "22"
                                   "executable" "/n" "root" "/r" "workspace" "/w"))))
    (is (refusal-of (lambda () (validate-hello (hello "protocol" 1)))))
    (is (refusal-of (lambda () (validate-hello (hello "hash" "short")))))
    (is (refusal-of (lambda () (validate-hello (hello "kind" "script")))))
    (is (refusal-of (lambda () (validate-hello (hello "platform" "win32")))))
    (is (refusal-of (lambda () (validate-hello (hello "workspace" "rel")))))))

(test stream-endpoints-carry-a-path-and-a-capability
  (let ((validated (validate-stream-endpoint (list "path" "/run/s.sock" "capability" +hash+))))
    (is (equal "/run/s.sock" (getf validated :path))))
  (is (refusal-of (lambda () (validate-stream-endpoint (list "path" "/x" "capability" "cap"))))))

(test exit-facts-may-carry-a-code-or-a-signal
  (is (equal '(:exit-code 0 :signal nil) (validate-outcome (list "exitCode" 0 "signal" nil))))
  (is (equal '(:exit-code nil :signal "KILL")
             (validate-outcome (list "exitCode" nil "signal" "KILL"))))
  (is (refusal-of (lambda () (validate-outcome (list "exitCode" "0" "signal" nil))))))

(test output-snapshots-are-positioned-bounded-tails
  (is (equal 4 (getf (validate-output-snapshot +snapshot+) :total-bytes)))
  (is (refusal-of (lambda () (validate-output-snapshot (list "tail" 1 "totalBytes" 4)))))
  (is (refusal-of (lambda () (validate-output-snapshot (list "tail" "AA" "totalBytes" -1)))))
  ;; The frame limit doubles the budget for base64 and caps at 64 MiB.
  (is (= (+ (* 1024 2) 1024) (output-snapshot-frame-limit 1024)))
  (is (= (* 64 1024 1024) (output-snapshot-frame-limit (* 64 1024 1024)))))

(eikonal.harness.util.test-support:define-test-runner run-tests ssh-suite "Harness SSH protocol Common Lisp port")
