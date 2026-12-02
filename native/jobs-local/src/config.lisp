;;;; config.lisp --- the provider-owned admission configuration
;;;;
;;;; Port of `LocalJobRegistry.Config' — the one knob governing how many live jobs
;;;; one owner may hold, plus the id scheme fixtures name up front — from
;;;; `jobs/jobs-local/src/index.ts'.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   Configuration is a constructor argument
;;;;     `static Config' on the service becomes the row's `:CONFIGURATION'
;;;;     (the `:CONFIG' spelling is accepted too, so the tree's existing hosted
;;;;     rule needs only its class and package renamed).  INITIALIZE-INSTANCE runs
;;;;     RESOLVE-CONFIGURATION once and the instance reads its own resolved slot;
;;;;     nothing here calls `cordis:service-config' and no body resolves a service
;;;;     through `cordis:context-get'.
;;;;   The bounds are a schema plus one integer test
;;;;     `z.number().step(1).min(1).max(MAX_SAFE_INTEGER).default(10)' is a
;;;;     schemastery number with the same step, bounds, and default, plus an
;;;;     INTEGERP test in VALIDATE-CONFIG.  The test exists because a JavaScript
;;;;     `z.number()' refuses NaN and an infinity while a Common Lisp number does
;;;;     not: a NaN slips past both range comparisons, so the one check that names
;;;;     "a positive safe integer" is stated once, in the language of the port.
;;;;   A refused value keeps its own diagnostic
;;;;     The schema's issues and the integer test both become the SAME issue list
;;;;     that a Cordis validator returns, so a refused construction (or a refused
;;;;     hosted-row load, which constructs through the same argument) reports what
;;;;     failed without a second refusal channel.

(in-package #:eikonal.harness.native.jobs-local)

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

(defconfig-view jobs-local-config
    (:documentation "The resolved admission configuration for one local job registry."
     :schema +config-schema+
     :schema-documentation
     "The service's configuration shape: the per-owner admission limit and the id scheme.

`:ID-MODE' defaults to `random' and is one of `+ID-MODES+'.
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
service's configuration argument consumes.  The INTEGERP test is the NaN-and-
infinity guard described in the file header."
  (multiple-value-bind (value issues) (schemastery:schema-validate +config-schema+ config)
    (if issues
        (values nil issues)
        (let ((limit (getf value :max-concurrent-jobs-per-owner)))
          (if (and (integerp limit) (<= 1 limit +max-safe-integer+))
              (values value nil)
              (values nil
                      (list (list "maxConcurrentJobsPerOwner must be a positive safe integer"
                                  (list :max-concurrent-jobs-per-owner)))))))))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer its resolved plist, or signal the issues.

This is the constructor's one configuration read: a bad admission limit fails the
composition before the service can be mounted, which is what the source's
`static Config' validator bought at load time."
  (multiple-value-bind (resolved issues) (validate-config configuration)
    (if issues
        (error 'cordis:validation-error :issues issues)
        resolved)))
