;;;; retry-policy.lisp --- provider-owned request-retry policy resolution
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/retry-policy.ts).
;;;;
;;;; An adapter exposes one resolved policy per registered provider route, and
;;;; the optional retry plugin executes it.  This file is the resolution half: it
;;;; validates, defaults, and detaches a provider's declared configuration.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The timer ceiling is gone
;;;;     `initialDelayMs` and `maxDelayMs` are capped at MAX_TIMER_DELAY_MS
;;;;     upstream, which exists only because Node's `setTimeout` silently clamps a
;;;;     larger value to one millisecond.  EIKONAL.HARNESS.UTIL.TIMEOUT drops that constant
;;;;     for the same reason and this file drops its use: the bound is a
;;;;     positive finite number and nothing else.
;;;;
;;;;   Modes are keywords
;;;;     `mode: 'normal'` is `:mode :normal`, which is how this port spells a
;;;;     closed union tag everywhere.  A configuration therefore arrives with
;;;;     `:NORMAL` or `:ALWAYS`, and a diagnostic renders the tag as PRIN1 does.
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `initialDelayMs` is `:INITIAL-DELAY-MS` and `retryableCodes` is
;;;;     `:RETRYABLE-CODES`, which is how this port spells every multi-word key.
;;;;;
;;;;   The schema and the resolver both stay
;;;;     Upstream validates the same rules twice, once as a Cordis schema an
;;;;     adapter embeds and once in the resolver, and this port keeps both for
;;;;     the same reason: the schema is what a configuration surface renders and
;;;;     the resolver is what captures the immutable policy, and the two answer
;;;;     different questions.  The resolver's checks are the authoritative ones.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; Defaults
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-max-retries+ 5
  :test #'equalp
  :documentation "Eligible retries after the first request when a provider declares none.")

(alexandria:define-constant +default-initial-delay-ms+ 500
  :test #'equalp
  :documentation "First local exponential-backoff delay in milliseconds.")

(alexandria:define-constant +default-max-delay-ms+ 10000
  :test #'equalp
  :documentation "Largest locally scheduled or accepted provider delay in milliseconds.")

(alexandria:define-constant +default-jitter-ratio+ 0.1
  :test #'equalp
  :documentation "Symmetric random multiplier range around one.")

(alexandria:define-constant +default-retryable-codes+ (vector +empty-response-code+ "RATE_LIMIT" "SERVER" "TIMEOUT" "TRANSPORT")
  :test #'equalp
  :documentation "The failure codes a provider retries when it declares none.

The empty-response code leads because a degenerate completion produced nothing
durable, so repeating it cannot duplicate an effect.")

;;; ---------------------------------------------------------------------------
;;; The configuration schema
;;; ---------------------------------------------------------------------------

(defparameter +backoff-schema+
  (schemastery:schema-object
   (list :initial-delay-ms
         (schemastery:schema-default (schemastery:schema-number) +default-initial-delay-ms+)
         :max-delay-ms
         (schemastery:schema-default (schemastery:schema-number) +default-max-delay-ms+)
         :jitter-ratio
         (schemastery:schema-default
          (schemastery:schema-max (schemastery:schema-min (schemastery:schema-number) 0) 1)
          +default-jitter-ratio+)))
  "The shared backoff shape, embedded by both retry modes.")

(defparameter +normal-policy-schema+
  (schemastery:schema-object
   (list :mode (schemastery:schema-required (schemastery:schema-const :normal))
         :max-retries
         (schemastery:schema-default
          (schemastery:schema-max
           (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 0)
           +max-safe-integer+)
          +default-max-retries+)
         :retryable-codes
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          +default-retryable-codes+)
         :backoff +backoff-schema+))
  "Bounded transient retry, the mode a provider that declares nothing gets.")

(defparameter +always-policy-schema+
  (schemastery:schema-object
   (list :mode (schemastery:schema-required (schemastery:schema-const :always))
         :backoff +backoff-schema+))
  "Unbounded retry for every model-request failure on one route.")

(defparameter +retry-policy-schema+
  (schemastery:schema-union (list +normal-policy-schema+ +always-policy-schema+))
  "The Cordis schema each concrete provider configuration embeds.

The union is tried in order, so a configuration stating :MODE :ALWAYS resolves
against the always member; a normal-only field retained by a layered
configuration is discarded there rather than refused, which is what makes
switching modes back and forth possible.")

;;; ---------------------------------------------------------------------------
;;; Resolving one policy
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +normal-policy-keys+ '(:mode :max-retries :retryable-codes :backoff)
  :test #'equalp
  :documentation "The keys a normal policy states.")

(alexandria:define-constant +always-policy-keys+ '(:mode :max-retries :retryable-codes :backoff)
  :test #'equalp
  :documentation "The keys an always policy states.

Layered configuration can retain the normal-only fields after a switch to always
mode, so they are admitted here and then ignored: a configuration that names them
is not refused, and a configuration that names a key neither mode has is.")

(alexandria:define-constant +backoff-keys+ '(:initial-delay-ms :max-delay-ms :jitter-ratio)
  :test #'equalp
  :documentation "The keys a backoff object states.")

(defun %validate-keys (value allowed path)
  "Signal when VALUE states a key outside ALLOWED.

The check is what turns a typo into a diagnostic naming the path it is under,
rather than a silently ignored setting."
  (loop for (key) on value by #'cddr
        unless (member key allowed :test #'eq)
          do (error 'retry-policy-unknown-key-error :path path :key key)))

(defun %resolve-backoff (config path)
  "Resolve and detach the backoff CONFIG declares under PATH.

Absent members take their defaults.  The three relations the original checks are
kept: each delay is positive and finite, the first does not exceed the maximum,
and the jitter ratio is a fraction.  The ceiling the original also checks is gone;
see the file header."
  (when config
    (%validate-keys config +backoff-keys+ path))
  (let ((initial-delay-ms (or (getf config :initial-delay-ms) +default-initial-delay-ms+))
        (max-delay-ms (or (getf config :max-delay-ms) +default-max-delay-ms+))
        (jitter-ratio (or (getf config :jitter-ratio) +default-jitter-ratio+)))
    (unless (and (%finite-real-p initial-delay-ms) (plusp initial-delay-ms))
      (error 'retry-policy-delay-not-positive-finite-error
             :path path :member "initial-delay-ms"))
    (unless (and (%finite-real-p max-delay-ms) (plusp max-delay-ms))
      (error 'retry-policy-delay-not-positive-finite-error
             :path path :member "max-delay-ms"))
    (when (> initial-delay-ms max-delay-ms)
      (error 'retry-policy-delay-order-error :path path))
    (unless (and (%finite-real-p jitter-ratio) (<= 0 jitter-ratio 1))
      (error 'retry-policy-jitter-ratio-error :path path))
    (list :initial-delay-ms initial-delay-ms
          :max-delay-ms max-delay-ms
          :jitter-ratio jitter-ratio)))

(defun resolve-retry-policy (config path)
  "Validate, default, and detach one provider-owned retry policy.

CONFIG is the provider's optional configuration; its absence selects the normal
defaults.  PATH is the diagnostic path naming the provider config that owns the
value, so every message says where to fix it.  The result is a plist safe to
capture in provider registration state, carrying :MODE and the backoff members,
plus :MAX-RETRIES and :RETRYABLE-CODES in normal mode."
  (if (null config)
      (list* :mode :normal
             :max-retries +default-max-retries+
             :retryable-codes +default-retryable-codes+
             (%resolve-backoff nil (format nil "~a.backoff" path)))
      (case (getf config :mode)
        (:normal
         (%validate-keys config +normal-policy-keys+ path)
         (let ((max-retries (or (getf config :max-retries) +default-max-retries+))
               (retryable-codes (or (getf config :retryable-codes)
                                    +default-retryable-codes+)))
           (unless (and (%safe-integer-p max-retries) (not (minusp max-retries)))
             (error 'retry-policy-max-retries-error :path path))
           (when (zerop (length retryable-codes))
             (error 'retry-policy-codes-empty-error :path path))
           (unless (every (lambda (code) (and (stringp code) (plusp (length code))))
                          retryable-codes)
             (error 'retry-policy-codes-not-strings-error :path path))
           (unless (= (length (remove-duplicates retryable-codes :test #'equal))
                      (length retryable-codes))
             (error 'retry-policy-codes-duplicate-error :path path))
           (list* :mode :normal
                  :max-retries max-retries
                  :retryable-codes (subseq retryable-codes 0)
                  (%resolve-backoff (getf config :backoff)
                                    (format nil "~a.backoff" path)))))
        (:always
         (%validate-keys config +always-policy-keys+ path)
         (list* :mode :always
                (%resolve-backoff (getf config :backoff) (format nil "~a.backoff" path))))
        (t (error 'retry-policy-mode-error :path path)))))

;;; ---------------------------------------------------------------------------
;;; Reading a resolved policy
;;; ---------------------------------------------------------------------------

(defun retry-policy-mode (policy)
  "The mode POLICY resolved to, :NORMAL or :ALWAYS."
  (getf policy :mode))

(defun retry-policy-max-retries (policy)
  "The retry ceiling POLICY carries, or NIL in always mode.

Always mode has no ceiling: it retries until success, cancellation, or disposal."
  (getf policy :max-retries))

(defun retry-policy-retryable-codes (policy)
  "The failure codes POLICY retries, or NIL in always mode."
  (getf policy :retryable-codes))

(defun retry-policy-initial-delay-ms (policy)
  "POLICY's first local exponential-backoff delay in milliseconds."
  (getf policy :initial-delay-ms))

(defun retry-policy-max-delay-ms (policy)
  "POLICY's largest locally scheduled or accepted provider delay in milliseconds."
  (getf policy :max-delay-ms))

(defun retry-policy-jitter-ratio (policy)
  "POLICY's symmetric random multiplier range around one."
  (getf policy :jitter-ratio))
