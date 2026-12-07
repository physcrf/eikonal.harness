;;;; config.lisp --- the backend configuration's contract
;;;;
;;;; Port of `terminal-bash/tests/config.spec.ts'.  The pwsh half of the dialect
;;;; resolution is not ported, because the dialect itself is not; every case that
;;;; does not name pwsh is here, and the two that do are recorded in LOG.MD's §八.

(in-package #:eikonal.harness.native.terminal-bash/tests)

(in-suite terminal-bash-suite)

(defun raw-config (&rest overrides)
  "A raw configuration, plus OVERRIDES.

The base is the original spec's own fixture: the caps are small so the composition
rules are reachable, and the poll interval is the handoff grace's own lower bound
  rather than the schema's."
  (let ((config (list :backend-type "shell"
                      :rows 24 :cols 80
                      :scrollback-max-bytes 1024 :max-read-bytes 512
                      :poll-interval-ms 10 :handoff-grace-ms 50)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf config key) value))
    config))

(defun schema-resolved-for (raw)
  "RAW's answer after the schema, or an error naming the issues.

A case that means a configuration to be valid says so by calling this; a case
that means it to be refused reads the two values directly."
  (multiple-value-bind (value issues) (check-config raw)
    (when issues
      (error "the test configuration did not validate: ~s" issues))
    value))

(defun schema-resolved (&rest overrides)
  "RAW-CONFIG's answer after the schema."
  (schema-resolved-for (apply #'raw-config overrides)))

(defun resolved (&rest overrides)
  "A schema-resolved configuration, resolved for its dialect, plus OVERRIDES.

The overrides are applied to the RAW configuration, so a case can put a value
through both the schema and the resolver — and see the resolver's dialect
defaults replace an empty shell specification."
  (resolve-config (apply #'schema-resolved overrides)))

;;; ---------------------------------------------------------------------------
;;; The schema and the bounds
;;; ---------------------------------------------------------------------------

(test the-schema-materializes-every-numeric-default
  ;; The bare schema, with nothing but the one required member stated.
  (let ((config (schema-resolved-for (list :backend-type "shell"))))
    (is (equal "shell" (getf config :backend-type)))
    (is (eq +bash-dialect+ (getf config :shell-dialect)))
    (is (= 40 (getf config :rows)))
    (is (= 160 (getf config :cols)))
    (is (= 10000 (getf config :scrollback-lines)))
    (is (= 4194304 (getf config :scrollback-max-bytes)))
    (is (= 262144 (getf config :max-read-bytes)))
    (is (= 50 (getf config :poll-interval-ms)))
    (is (= 150 (getf config :exact-probe-after-ms)))
    (is (= 3000 (getf config :idle-silence-ms)))
    (is (= 500 (getf config :handoff-grace-ms)))
    (is (= 30000 (getf config :timeout-ms)))
    (is (= 3000 (getf config :dispose-grace-ms)))
    ;; An omitted shell path stays omitted, and an omitted argument array is
    ;; materialized empty — both of which the resolver reads as `unset', which is
    ;; what lets the dialect's own default win.
    (is (null (getf config :shell-path)))
    (is (equalp #() (getf config :shell-args)))))

(test the-schema-refuses-a-dialect-this-port-does-not-support
  ;; The pwsh dialect is out of scope; a config that states it is refused rather
  ;; than silently downgraded to bash.  The schema answers two values rather than
  ;; signalling, which is the shape Cordis's config validator expects.
  (multiple-value-bind (value issues)
      (check-config (raw-config :shell-dialect :pwsh))
    (is (null value))
    (is (not (null issues)))))

(test accepts-resolved-positive-bounds
  (is (not (null (validate-config (resolved)))))
  (is (not (null (validate-config (resolved :rows 1))))))

(test rejects-empty-names-invalid-numbers-and-a-read-cap-above-retention
  (is (signalled-with "backendType"
                      (lambda () (validate-config (resolved :backend-type "")))))
  ;; The shell path is checked before anything else, so a raw config that states
  ;; an empty one is refused for that reason and not for its absent bounds.
  (is (signalled-with "shellPath"
                      (lambda () (validate-config (raw-config :shell-path "")))))
  (is (signalled-with "rows" (lambda () (validate-config (resolved :rows 0)))))
  (is (signalled-with "rows" (lambda () (validate-config (resolved :rows 1.5)))))
  (is (signalled-with "must not exceed"
                      (lambda () (validate-config (resolved :max-read-bytes 2048))))))

(test rejects-a-handoff-grace-shorter-than-one-readiness-poll
  (is (signalled-with "handoffGraceMs must be at least pollIntervalMs"
                      (lambda () (validate-config (resolved :handoff-grace-ms 9
                                                            :poll-interval-ms 10)))))
  (is (not (null (validate-config (resolved :handoff-grace-ms 10
                                            :poll-interval-ms 10))))))

(test safe-integers-are-bounded-like-the-originals
  (is (safe-integer-p 1))
  (is (safe-integer-p (1- (ash 1 53))))
  (is (not (safe-integer-p (ash 1 53))))
  (is (not (safe-integer-p 1.5))))

;;; ---------------------------------------------------------------------------
;;; Dialect resolution
;;; ---------------------------------------------------------------------------

(test defaults-bash-argv-to-the-interactive-profile-free-form
  (let ((config (resolved)))
    (is (eq +bash-dialect+ (getf config :shell-dialect)))
    (is (string= +default-bash-shell+ (getf config :shell-path)))
    (is (equalp +default-bash-args+ (getf config :shell-args)))))

(test lets-an-explicit-shell-specification-win-over-the-dialect-defaults
  (let ((config (resolved :shell-path "/custom/bash" :shell-args #("-i" "-x"))))
    (is (string= "/custom/bash" (getf config :shell-path)))
    (is (equalp #("-i" "-x") (getf config :shell-args)))))

(test treats-empty-shell-values-as-unset
  ;; The schema library materializes an absent optional array as an empty vector in the
  ;; original; either way the resolver must read emptiness as `unset', or a real
  ;; bash spawn would start non-interactive without the controlled prompt.
  (let ((config (resolved :shell-path "" :shell-args #())))
    (is (string= +default-bash-shell+ (getf config :shell-path)))
    (is (equalp +default-bash-args+ (getf config :shell-args)))))

(test validates-the-effective-shell-path-not-only-the-raw-one
  (is (not (null (validate-config (resolved)))))
  ;; The effective path is the dialect default, so an omitted raw path still
  ;; validates; the empty raw path is also fine because the resolver replaced it.
  (is (not (null (validate-config (resolved :shell-path ""))))))
