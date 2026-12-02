;;;; transport.lisp --- the OTLP log transport's resolved settings
;;;;
;;;; Port of the decision half of `packages/telemetry/otel/src/transport.ts': the
;;;; collector settings one log pipeline exports with, resolved from the plugin's own
;;;; configuration over the environment's `OTEL_EXPORTER_OTLP_LOGS_*' variables.
;;;;
;;;; Differences from the original:
;;;;   No SDK, no exporter
;;;;     The original builds an `OTLPExporterBase' and an HTTP agent.  This port answers
;;;;     the resolved settings a transport needs — endpoint, timeout, compression,
;;;;     headers, keep-alive, user agent — so the network client stays the caller's.
;;;;   The environment is an argument
;;;;     `LOG-TRANSPORT-OPTIONS' takes the environment as an alist, which is what makes
;;;;     the precedence (explicit options over environment over defaults) testable.

(in-package #:eikonal.harness.native.telemetry-otel)

(alexandria:define-constant +default-timeout-millis+ 10000
  :test #'equalp
  :documentation "The SDK's default export timeout, in milliseconds.")

(alexandria:define-constant +compressions+ '("none" "gzip")
  :test #'equalp
  :documentation "The compressions an OTLP/HTTP exporter accepts.")

(alexandria:define-constant +default-compression+ "none"
  :test #'equalp
  :documentation "The SDK's default compression.")

(defun %env (environment name)
  "ENVIRONMENT's value for NAME, or NIL."
  (let ((entry (assoc name environment :test #'equal)))
    (and entry (plusp (length (cdr entry))) (cdr entry))))

(defun parse-otlp-headers (text)
  "TEXT (`k=v,k2=v2') parsed as an alist.

An entry without `=' is skipped, as the SDK's parser skips it: a malformed header must
not fail the export it was meant to accompany."
  (loop for pair in (and text (uiop:split-string text :separator ","))
        for equals = (position #\= pair)
        when (and equals (plusp equals))
          collect (cons (string-trim '(#\Space) (subseq pair 0 equals))
                        (string-trim '(#\Space) (subseq pair (1+ equals))))))

(defun log-transport-options (options &optional environment)
  "OPTIONS resolved to the settings one OTLP/HTTP log transport uses.

An explicit option wins over the environment's `OTEL_EXPORTER_OTLP_LOGS_*' variable,
which wins over the SDK default.  Headers merge in the same order, so a deployment can
add a collector header without restating the environment's."
  (let* ((environment (or environment '()))
         (timeout (or (getf options :timeout-millis)
                      (let ((value (%env environment "OTEL_EXPORTER_OTLP_LOGS_TIMEOUT")))
                        (and value (parse-integer value :junk-allowed t)))
                      +default-timeout-millis+))
         (compression (or (getf options :compression)
                          (%env environment "OTEL_EXPORTER_OTLP_LOGS_COMPRESSION")
                          +default-compression+))
         (explicit (getf options :headers))
         (env-headers (parse-otlp-headers (%env environment "OTEL_EXPORTER_OTLP_LOGS_HEADERS")))
         ;; The deployment's own header replaces the environment's of the same name.
         (merged (append (remove-if (lambda (entry) (assoc (car entry) explicit :test #'equal))
                                    env-headers)
                         explicit)))
    (unless (and (integerp timeout) (plusp timeout))
      (error "telemetry: the export timeout must be a positive integer of milliseconds"))
    (unless (member compression +compressions+ :test #'equal)
      (error "telemetry: ~s is not a supported compression" compression))
    (list :url (getf options :url)
          :timeout-millis timeout
          :compression compression
          ;; The JSON content type is always present, and an explicit header of the same
          ;; name overrides it rather than duplicating it.
          ;; The JSON content type is always present; an explicit header of the same
          ;; name overrides it rather than appearing twice.
          :headers (cons (cons "Content-Type" "application/json")
                         (remove-if (lambda (entry) (equal (car entry) "Content-Type"))
                                    merged))
          :keep-alive (if (member :keep-alive options) (getf options :keep-alive) t)
          :user-agent (getf options :user-agent))))
