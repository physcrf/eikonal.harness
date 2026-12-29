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
;;;;     nothing here does a runtime service lookup.
;;;;   The bounds are a DEFCONFIG plus one integer test
;;;;     `z.number().step(1).min(1).max(MAX_SAFE_INTEGER).default(10)' is a
;;;;     DEFCONFIG number field whose native projection carries the same step,
;;;;     bounds, and default, plus an INTEGERP test in RESOLVE-CONFIGURATION.
;;;;     The test exists because a JavaScript `z.number()' refuses NaN and an
;;;;     infinity while a Common Lisp number does not: a NaN slips past both range
;;;;     comparisons, so the one check that names "a positive safe integer" is
;;;;     stated once, in the language of the port.
;;;;   A refused value keeps its own diagnostic
;;;;     An out-of-range admission limit becomes the SAME issue list that a Cordis
;;;;     validator returns, so a refused construction (or a refused hosted-row
;;;;     load, which constructs through the same argument) reports what failed
;;;;     without a second refusal channel.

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

(defconfig jobs-local-config
  ((id-mode
    :type (:member "random" "sequential")
    :default "random"
    :documentation "The id scheme the registry mints: random hex or a per-kind counter.")
   (max-concurrent-jobs-per-owner
    :type :number
    :default 10
    :schema (schema-default
             (schema-max
              (schema-min
               (schema-step (schema-number) 1)
               1)
              +max-safe-integer+)
             +default-max-concurrent-jobs-per-owner+)
    :documentation
    "The maximum number of live jobs in one exact-owner bucket.")))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer its resolved plist, or signal the issues.

CONFIGURATION is the JOBS-LOCAL-CONFIG the composition built; a raw plist is
accepted for a direct caller.  The typed object applies the defaults and checks
the id scheme, and the INTEGERP test below is the NaN-and-infinity guard described
in the file header.  This is the constructor's one configuration read: a bad
admission limit fails the composition before the service can be mounted, which is
what the source's `static Config' validator bought at load time."
  (let* ((config (if (typep configuration 'jobs-local-config)
                     configuration
                     (make-jobs-local-config (or configuration '()))))
         (id-mode (jobs-local-config-id-mode config))
         (limit (jobs-local-config-max-concurrent-jobs-per-owner config)))
    (if (and (integerp limit) (<= 1 limit +max-safe-integer+))
        (list :id-mode id-mode
              :max-concurrent-jobs-per-owner limit)
        (error 'validation-error
               :issues (list (list "maxConcurrentJobsPerOwner must be a positive safe integer"
                                   (list :max-concurrent-jobs-per-owner)))))))
