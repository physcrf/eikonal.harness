;;;; download-error.lisp --- safe, structured download diagnostics
;;;;
;;;; Port of
;;;; `packages/experimental/speech-to-text-sensevoice/src/download-error.ts':
;;;; classify native network and filesystem causes without publishing their
;;;; messages, and word the preparation failure a client sees.
;;;;
;;;; Differences from the original:
;;;;   A failure is a plist, not an Error instance
;;;;     The original walks `error.cause', `AggregateError.errors', `error.code',
;;;;     and the TimeoutReason class.  A condition carries no such members here, so
;;;;     the walker accepts a plist tree of `(:NAME … :CODE … :MESSAGE … :CAUSE …)'
;;;;     with `:ERRORS' for an aggregate; the caller adapts its condition once.
;;;;   `TimeoutReason' is `:TIMEOUT' in the tree
;;;;     A failure whose `:NAME' is "TimeoutError" or whose `:TIMEOUT' is true is
;;;;     the timeout category, which is what the class test upstream means.

(in-package #:eikonal.harness.experimental.speech-to-text-sensevoice)

(defparameter +download-codes+
  '(("dns" . "^(ENOTFOUND|EAI_AGAIN)$")
    ("timeout" . "^(ETIMEDOUT|ERR_SOCKET_CONNECTION_TIMEOUT|UND_ERR_(CONNECT|HEADERS|BODY)_TIMEOUT)$")
    ("certificate" . "^(CERT_[A-Z_]+|ERR_TLS_CERT_ALTNAME_INVALID|DEPTH_ZERO_SELF_SIGNED_CERT|SELF_SIGNED_CERT_IN_CHAIN|UNABLE_TO_VERIFY_LEAF_SIGNATURE|UNABLE_TO_GET_ISSUER_CERT_LOCALLY)$")
    ("storage" . "^(ENOSPC|EDQUOT|EACCES|EPERM|EROFS)$")
    ("network" . "^(ECONNREFUSED|ECONNRESET|ENETUNREACH|EHOSTUNREACH|EPIPE|UND_ERR_SOCKET)$"))
  "Recognized diagnostic codes by failure category, in matching order.")

(defun %field (failure name)
  (nth-value 0 (json-object-field failure name)))

(defun classify-download-failure (failure)
  "Inspect one failure tree without publishing its messages.

Answers `(:REASON <dns|timeout|certificate|storage|network|unknown> [:CODE …])'.
FAILURE is a plist with `:NAME', optional `:CODE', `:MESSAGE', `:TIMEOUT', a
`:CAUSE', and `:ERRORS' for an aggregate; the walker visits the whole tree once."
  (let ((pending (list failure))
        (visited '())
        (reason "unknown"))
    (loop while pending do
      (let ((error (pop pending)))
        (when (and (json-object-p error)
                   (not (member error visited :test #'eq)))
          (push error visited)
          (let* ((name (getf error :name))
                 (code (getf error :code))
                 (timed-out (or (getf error :timeout) (equal name "TimeoutError")))
                 (category (and (not timed-out)
                                (loop for (kind . pattern) in +download-codes+
                                      when (and (stringp code) (scan pattern code))
                                        return (list kind code)))))
            (when timed-out
              (return-from classify-download-failure (list :reason "timeout")))
            (when category
              (return-from classify-download-failure
                (list :reason (first category) :code (second category))))
            (when (and (equal name "TypeError")
                       (equal (getf error :message) "fetch failed"))
              (setf reason "network"))
            (when (getf error :cause)
              (push (getf error :cause) pending))
            (when (vectorp (getf error :errors))
              (loop for member across (getf error :errors)
                    do (push member pending)))))))
    (list :reason reason)))

(define-condition speech-download-error (error)
  ((download :initarg :download :reader speech-download-error-download))
  (:report (lambda (condition stream)
             (let* ((download (speech-download-error-download condition))
                    (resource (%field download "resource"))
                    (source (%field download "source"))
                    (reason (%field download "reason"))
                    (code (%field download "code"))
                    (status (%field download "status")))
               (format stream "Unable to prepare ~a from ~a: ~a~a~a"
                       resource source reason
                       (if code (format nil " (~a)" code) "")
                       (if status (format nil " (HTTP ~a)" status) "")))))
  (:documentation
   "A preparation error whose public details exclude raw causes, credentials, signed URLs, and local paths."))
