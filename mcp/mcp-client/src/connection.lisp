;;;; connection.lisp --- the reconnect policy
;;;;
;;;; Port of `resolveReconnectPolicy' in `packages/mcp/mcp-client/src/connection.ts': the
;;;; defaults a transport reconnects with, and how a stated policy is validated.

(in-package #:eikonal.harness.mcp.mcp-client)

(defparameter +reconnect-defaults+
  '(:max-attempts 5 :initial-delay-ms 500 :max-delay-ms 10000 :jitter-p nil)
  "The policy a connection uses when its configuration states none.")

(defparameter +default-max-instruction-bytes+ 32768
  "The instruction budget an MCP server's prompt may spend.")

(defun resolve-reconnect-policy (config path)
  "CONFIG's reconnect policy, refusing values a reconnect loop cannot honour.

A negative attempt count or a backwards delay would make the loop either never stop or
sleep longer than its own ceiling; both are configuration mistakes, so the path names the
offending entry."
  (let* ((merged (append (loop for (key value) on config by #'cddr
                               append (list key value))
                         (loop for (key value) on +reconnect-defaults+ by #'cddr
                               unless (member key config :test #'eq)
                                 append (list key value))))
         (attempts (getf merged :max-attempts))
         (initial (getf merged :initial-delay-ms))
         (maximum (getf merged :max-delay-ms)))
    (unless (and (integerp attempts) (not (minusp attempts)))
      (error "~a: reconnect maxAttempts must be a non-negative integer" path))
    (unless (and (realp initial) (not (minusp initial)))
      (error "~a: reconnect initialDelayMs must be non-negative" path))
    (unless (and (realp maximum) (not (minusp maximum)))
      (error "~a: reconnect maxDelayMs must be non-negative" path))
    (when (> initial maximum)
      (error "~a: reconnect initialDelayMs must not exceed maxDelayMs" path))
    merged))
