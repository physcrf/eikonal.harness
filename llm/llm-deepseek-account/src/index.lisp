;;;; index.lisp --- the account route's configuration generation
;;;;
;;;; Port of `packages/llm/llm-deepseek-account/src/config.ts'.
;;;;
;;;; Differences from the original:
;;;;   Options are a plist
;;;;     The original's `Config' carries `Volatile' references read through `.get()';
;;;;     here the generation is already plain, so `PLAIN-ACCOUNT-OPTIONS' is a copy.
;;;;   Override validation reuses the protocol resolver
;;;;     `resolveOverride' validates each declared field by resolving a stand-in
;;;;     image-capable model, exactly as the original does, so the cross-field rules
;;;;     live in one place.
;;;;   The account service is not ported
;;;;     Authentication and the listing fetch belong to the account service this port
;;;;     does not carry; this module owns the settings facts: the listing endpoint,
;;;;     the timeouts, and the validated overrides.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

(defparameter +plugin-name+ "llm-deepseek-account"
  "The plugin's own name, which doubles as its settings namespace.")

(defparameter +provider+ "deepseek-official"
  "The provider route this package configures.")

(defparameter +default-models-timeout-ms+ 5000
  "Default deadline of one model-listing request.")

(defparameter +default-models-max-age-ms+ 600000
  "Default listing age after which the next access refreshes it.")

(defparameter +max-timer-delay-ms+ 2147483647
  "The largest delay a platform timer represents.")

(defun plain-account-options (config)
  "CONFIG as the detached inputs `RESOLVE-ACCOUNT-OPTIONS' takes.

The original reads each `Volatile' here; this port's generation is already plain, so
the copy only keeps the caller's plist from being mutated."
  (copy-list config))

(defun listing-endpoint (base-url)
  "The `/models' URL at BASE-URL's origin.

The account token is only ever sent to the Messages origin, so the listing endpoint
never borrows another host's path."
  (let* ((scheme-end (or (search "://" base-url) 0))
         (rest (subseq base-url (+ scheme-end 3)))
         (slash (position #\/ rest))
         (authority (if slash (subseq rest 0 slash) rest)))
    (format nil "~a/models"
            (subseq base-url 0 (+ scheme-end 3 (length authority))))))

(defun %declared-override-fields (override)
  "OVERRIDE without its unset members, as a flat plist.

An absent list materializes as an empty vector in the parsed configuration, which
reads as inherited rather than declared."
  (loop for (key value) on override by #'cddr
        unless (or (null value)
                   (and (vectorp value) (zerop (length value))))
          append (list key value)))

(defun resolve-override (id override)
  "OVERRIDE validated for model ID, holding only its declared fields."
  (when (zerop (length id))
    (error "llm-deepseek-account: modelOverrides keys must be non-empty model ids"))
  (when (member :id override :test #'eq)
    (error (format nil "llm-deepseek-account: modelOverrides.~a sets \"id\", which is its key" id)))
  (let ((declared (%declared-override-fields override)))
    (handler-case
        ;; A stand-in image-capable model checks every declared field, so the
        ;; cross-field rules an override meets after a listing loads apply here too.
        (resolve-adapter-options
         (list :models (vector (append (list :input-modalities #(:text :image) :id id)
                                       declared)))
         nil)
      (error (condition)
        (error (format nil "llm-deepseek-account: modelOverrides.~a is invalid: ~a" id condition))))
    declared))

(defun %positive-timeout-p (value)
  (and (realp value) (plusp value) (<= value +max-timer-delay-ms+)))

(defun resolve-account-options (options &optional environment)
  "OPTIONS resolved to the account route's validated facts.

Answers `(:protocol … :catalog (:url … :timeout-ms … :max-age-ms …) :model-overrides
((ID . FIELDS) …))'."
  (when (member :models options :test #'eq)
    (error (concatenate 'string
                        "llm-deepseek-account: models is no longer configurable; the account /models listing supplies the catalog. "
                        "Remove models from this entry and adjust single models with modelOverrides.<model id>")))
  (let ((timeout (or (getf options :models-timeout-ms) +default-models-timeout-ms+))
        (max-age (or (getf options :models-max-age-ms) +default-models-max-age-ms+))
        (overrides (getf options :model-overrides)))
    (unless (%positive-timeout-p timeout)
      (error (format nil "llm-deepseek-account: modelsTimeoutMs must be a positive finite number no greater than ~a"
                     +max-timer-delay-ms+)))
    (unless (and (integerp max-age) (not (minusp max-age)))
      (error "llm-deepseek-account: modelsMaxAgeMs must be a non-negative safe integer"))
    (let* ((protocol-options (copy-list options))
           (protocol-options (list* :models-timeout-ms nil
                                    :models-max-age-ms nil
                                    :model-overrides nil
                                    protocol-options))
           (protocol (resolve-adapter-options protocol-options environment)))
      (list :protocol protocol
            :catalog (list :url (listing-endpoint (getf protocol :base-url))
                           :timeout-ms timeout
                           :max-age-ms max-age)
            :model-overrides (loop for (id override) on overrides by #'cddr
                                   collect (cons id (resolve-override id override)))))))
