;;;; config.lisp --- the provider-owned admission configuration
;;;;
;;;; Port of `LocalJobRegistry.Config' — the one knob governing how many live jobs
;;;; one owner may hold — from `jobs/jobs-local/src/index.ts'.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `maxConcurrentJobsPerOwner' is `:MAX-CONCURRENT-JOBS-PER-OWNER' here,
;;;;     which is how this port spells every multi-word key, and `static Config'
;;;;     becomes the service's CONFIG slot, as it does for every other service.
;;;;   The bounds are a schema plus one integer test
;;;;     `z.number().step(1).min(1).max(MAX_SAFE_INTEGER).default(10)' is a
;;;;     schemastery number with the same step, bounds, and default, plus an
;;;;     INTEGERP test in VALIDATE-CONFIG.  The test exists because a JavaScript
;;;;     `z.number()' refuses NaN and an infinity while a Common Lisp number does
;;;;     not: a NaN slips past both range comparisons, so the one check that names
;;;;     "a positive safe integer" is stated once, in the language of the port.
;;;;   A refused value keeps its own diagnostic
;;;;     The schema's issues and the integer test both become the SAME issue list
;;;;     that a Cordis validator returns, so a refused load reports what failed
;;;;     without a second refusal channel.

(in-package #:eikonal.harness.jobs.jobs-local)

(alexandria:define-constant +default-max-concurrent-jobs-per-owner+ 10
  :test #'equalp
  :documentation "Default maximum number of active jobs in one exact-owner bucket.")

(defparameter +max-safe-integer+ (1- (ash 1 53))
  "The largest integer a double-float carries without loss, `Number.MAX_SAFE_INTEGER'.

A Common Lisp integer is arbitrary precision, so the bound is what the original's
check is actually about.")

(alexandria:define-constant +id-modes+ '("random" "sequential")
  :test #'equalp
  :documentation "The id schemes the registry can mint: 16 random hex characters, or a per-kind counter.

`random' is the original's `<kind>-<16 hex>' shape; `sequential' is this port's
older `<kind>-N', kept for fixtures that name ids up front and for diagnostics.")

(defconfig jobs-local-config
    (:documentation "The resolved admission configuration for one local job registry."
     :schema +config-schema+
     :schema-documentation
     "The plugin's configuration shape: the per-owner admission limit.

`:MAX-CONCURRENT-JOBS-PER-OWNER' defaults to 10, is a whole number, and lies in
`[1, MAX_SAFE_INTEGER]'.")
  (id-mode
   :default "random"
   :schema (schemastery:schema-default
            (schemastery:schema-union
             (mapcar #'schemastery:schema-const +id-modes+))
            "random"))
  (max-concurrent-jobs-per-owner
   :schema (schemastery:schema-default
            (schemastery:schema-max
             (schemastery:schema-min
              (schemastery:schema-step (schemastery:schema-number) 1)
              1)
             +max-safe-integer+)
            +default-max-concurrent-jobs-per-owner+)))

(defun validate-config (config)
  "Validate CONFIG and answer `(VALUES RESOLVED NIL)', or `(VALUES NIL ISSUES)'.

Signals nothing: a refused value answers Cordis' issue list, which is what the
service's CONFIG slot consumes.  The INTEGERP test is the NaN-and-infinity guard
described in the file header."
  (multiple-value-bind (value issues) (schemastery:schema-validate +config-schema+ config)
    (if issues
        (values nil issues)
        (let ((limit (getf value :max-concurrent-jobs-per-owner)))
          (if (and (integerp limit) (<= 1 limit +max-safe-integer+))
              (values value nil)
              (values nil
                      (list (list "maxConcurrentJobsPerOwner must be a positive safe integer"
                                  (list :max-concurrent-jobs-per-owner)))))))))

(defun id-mode-of (registry)
  "The schema-resolved id scheme REGISTRY was configured with."
  (jobs-local-config-id-mode
   (make-jobs-local-config (cordis:service-config registry))))

(defun max-concurrent-jobs-per-owner (registry)
  "The schema-resolved per-owner active-job limit REGISTRY was configured with."
  (jobs-local-config-max-concurrent-jobs-per-owner
   (make-jobs-local-config (cordis:service-config registry))))
