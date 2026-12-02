;;;; config.lisp --- the Node provider's bounds
;;;;
;;;; Port of `packages/ptc-runtime/ptc-runtime-node/src/config.ts': the deployment-varying
;;;; bounds a Node PTC provider runs under, their defaults, and the validation that keeps a
;;;; nonsensical bound from becoming a runtime surprise.
;;;;
;;;; Differences from the original:
;;;;   Resolution and validation are one step
;;;;     The original lets the schema library fill the defaults and then validates.  `RESOLVE-NODE-CONFIG'
;;;;     fills the same defaults and applies the same checks, so a Lisp-built config is judged
;;;;     identically.
;;;;   A bound refusal is a native condition
;;;;     The original throws a bare `Error'.  `%CONFIG-FAIL' signals NODE-CONFIG-ERROR (see
;;;;     ERRORS.LISP) with the original's `ptc-runtime-node:' sentence, so a caller can route
;;;;     on the class or the code and still read the same diagnostic.

(in-package #:eikonal.harness.native.ptc-runtime-node)

(alexandria:define-constant +max-timer-delay-ms+ 2147483647
  :test #'equalp
  :documentation "The largest delay a timer accepts; a longer deadline would overflow it.")

(alexandria:define-constant +max-frame-length+ 4294967295
  :test #'equalp
  :documentation "The largest length an unsigned 32-bit frame can carry.")

(defparameter +node-config-defaults+
  (list :execution-mode :per-call
        :timeout-ms 120000
        :max-timeout-ms 600000
        :max-output-bytes 67108864
        :max-old-generation-size-mb 512
        :max-message-bytes 134217728
        :max-pending-calls 128
        :grace-ms 3000)
  "The loader defaults for the Node PTC provider.")

(defun %merged (config)
  (append config
          (loop for (key value) on +node-config-defaults+ by #'cddr
                unless (member key config :test #'eq)
                  append (list key value))))

(defun validate-node-config (config)
  "CONFIG validated, answering it.

Every numeric bound must be positive and finite; the three timer-shaped ones must fit the timer
range; the output cap must leave room for a frame header; the frame cap must fit an unsigned
32-bit length; and the two counts must be integers.  Each refusal names its member."
  (loop for (key value) on config by #'cddr
        when (numberp value)
          do (unless (plusp value)
               (%config-fail "~(~a~) must be positive and finite" key)))
  (dolist (key '(:timeout-ms :max-timeout-ms :grace-ms))
    (when (> (getf config key) +max-timer-delay-ms+)
      (%config-fail "~(~a~) exceeds the supported timer range" key)))
  (let ((output (getf config :max-output-bytes)))
    (unless (and (integerp output) (>= output 4))
      (%config-fail "maxOutputBytes must be an integer of at least 4")))
  (let ((message (getf config :max-message-bytes)))
    (unless (and (integerp message) (<= message +max-frame-length+))
      (%config-fail "maxMessageBytes must fit an unsigned 32-bit frame length")))
  (dolist (key '(:max-pending-calls :max-old-generation-size-mb))
    (unless (integerp (getf config key))
      (%config-fail "~(~a~) must be an integer" key)))
  config)

(defun resolve-node-config (config)
  "CONFIG with the loader defaults filled, validated.

`execution-mode' is `:per-call' or `:persistent-in-memory'; the launch selector is the caller's
(the two carriers differ in how a process is started, which is composition)."
  (let ((merged (%merged config)))
    (unless (member (getf merged :execution-mode) '(:per-call :persistent-in-memory) :test #'eq)
      (%config-fail "executionMode must be per-call or persistent-in-memory"))
    (validate-node-config merged)))
