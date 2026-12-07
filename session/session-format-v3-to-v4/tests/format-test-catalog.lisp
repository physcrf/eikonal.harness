;;;; catalog.lisp --- physical dispatch and the single-pass restore
;;;;
;;;; Port of tests/catalog.spec.ts, ten cases (one of them parameterized upstream).

(in-package #:eikonal.harness.session.session-format/tests)

(in-suite session-format-suite)

(test classifies-headers-and-restores-physical-rows-through-the-compiled-chain
  (let* ((calls 0)
         (migration (edge :create-stage (lambda (input) (incf calls) (stage-from-input input))))
         (current (catalog migration)))
    (is (same (list :status :migration-required
                    :stored-version 0
                    :target-version 1
                    :header (with-version +old-header+ 1))
              (session-format-catalog-read-header current +old-header+)))

    (let ((result (session-format-catalog-read-header current (list :version 2))))
      (is (eq :unsupported (getf result :status)))
      (is (eql 2 (getf result :stored-version)))
      (is (eql 1 (getf result :target-version))))

    (let ((result (session-format-catalog-read-header current (with-version +old-header+ 1))))
      (is (eq :current (getf result :status)))
      (is (eql 1 (getf result :stored-version)))
      (is (eql 1 (getf result :target-version))))

    (let ((result (session-format-catalog-read-header current (list :version "broken"))))
      (is (eq :malformed (getf result :status)))
      (is (eql 1 (getf result :target-version))))

    (let ((restore (restore current)))
      (session-format-restore-decode-row restore +event+)
      (let ((artifact (session-format-restore-finish restore)))
        (is (eql 1 (getf (getf artifact :header) :version)))
        (is (same (vector +event+) (getf artifact :events)))))
    (is (eql 1 calls))))

(test restores-current-rows-without-a-migration-and-encodes-one-record-at-a-time
  (let* ((current (catalog))
         (header (with-version +old-header+ 1)))
    (let ((restore (restore current header :current)))
      (session-format-restore-decode-row restore +event+)
      (is (same (list :header header
                      :inherited-event-count 0
                      :events (vector +event+))
                (session-format-restore-finish restore))))

    (is (same header (session-format-catalog-encode-current-header current header 0)))
    (is (same +event+ (session-format-catalog-encode-current-event current +event+)))
    (is (signalled-with "requires Session format v1"
                        (lambda () (session-format-catalog-encode-current-header
                                    current +old-header+ 0))))

    (let ((physical-only (restore current header :transformed)))
      (session-format-restore-decode-row physical-only +event+)
      (is (same (list :header header
                      :inherited-event-count 0
                      :events (vector +event+))
                (session-format-restore-finish physical-only))))

    (let ((transformed (restore current +old-header+ :transformed)))
      (session-format-restore-decode-row transformed +event+)
      (let ((artifact (session-format-restore-finish transformed)))
        (is (eql 1 (getf (getf artifact :header) :version)))
        (is (same (vector +event+) (getf artifact :events)))))))

(test classifies-migrated-target-validation-failures-as-unsupported
  ;; The original's parameterized case holds an Error and a bare string, which its
  ;; `error instanceof Error' test separates.  Everything thrown here is a
  ;; condition, so the two entries are a condition this module knows and one it
  ;; does not — the distinction the wrapper's subtype test is about.
  (dolist (failure (list (condition-of "target artifact is incompatible")
                         (make-condition 'session-format-error
                                         :message "non-Error target artifact refusal")))
    (let* ((current (create-session-format-catalog
                     :current-version 1
                     :codecs (list (codec 0) (codec 1))
                     :current-encoder (current-encoder)
                     :migrations (list (edge))
                     :restore-current #'identity
                     :restore-transformed-current (lambda (artifact)
                                                    (declare (ignore artifact))
                                                    (error failure))
                     :restore-current-header #'identity))
           (restore (restore current +old-header+ :transformed)))
      (session-format-restore-decode-row restore +event+)
      (let ((refusal (signalled-condition (lambda () (session-format-restore-finish restore)))))
        (is (typep refusal 'session-format-unsupported-migration-error))
        (is (eq failure (session-format-error-cause refusal)))))))

(test preserves-current-validation-failures-and-explicit-migration-refusals
  (let ((current-failure (condition-of "installed current validation failed")))
    (let ((restore (restore (create-session-format-catalog
                             :current-version 1
                             :codecs (list (codec 0) (codec 1))
                             :current-encoder (current-encoder)
                             :migrations (list (edge))
                             :restore-current (lambda (artifact)
                                                (declare (ignore artifact))
                                                (error current-failure))
                             :restore-transformed-current #'identity
                             :restore-current-header #'identity))))
      (is (eq current-failure
              (signalled-condition (lambda () (session-format-restore-finish restore)))))))

  (let ((explicit (make-condition 'session-format-unsupported-migration-error
                                  :message "explicit target refusal")))
    (let ((restore (restore (create-session-format-catalog
                             :current-version 1
                             :codecs (list (codec 0) (codec 1))
                             :current-encoder (current-encoder)
                             :migrations (list (edge))
                             :restore-current #'identity
                             :restore-transformed-current (lambda (artifact)
                                                            (declare (ignore artifact))
                                                            (error explicit))
                             :restore-current-header #'identity)
                            +old-header+ :transformed)))
      (is (eq explicit
              (signalled-condition (lambda () (session-format-restore-finish restore))))))))

(test rejects-a-current-encoder-that-returns-a-non-current-header
  (let* ((bad (make-session-format-current-encoder
               :encode-header (lambda (header inherited-event-count)
                                (declare (ignore inherited-event-count))
                                (with-version header 0))
               :encode-event #'identity))
         (current (catalog (edge) 1 (codec 0) bad)))
    (is (signalled-with "non-current header"
                        (lambda () (session-format-catalog-encode-current-header
                                    current (with-version +old-header+ 1) 0))))))

(test rejects-duplicate-missing-and-future-codec-declarations
  (flet ((build (&rest codecs)
           (apply #'create-session-format-catalog
                  (list :current-version 1
                        :migrations (list (edge))
                        :current-encoder (current-encoder)
                        :restore-current #'identity
                        :restore-transformed-current #'identity
                        :restore-current-header #'identity
                        :codecs codecs))))
    (is (signalled-with "codec v0 is duplicated"
                        (lambda () (build (codec 0) (codec 0) (codec 1)))))
    (is (signalled-with "codec v1 is missing" (lambda () (build (codec 0)))))
    (is (signalled-with "codec v2 is newer"
                        (lambda () (build (codec 0) (codec 1) (codec 2)))))))

(test preserves-unsupported-header-and-migration-failures
  (let* ((refusing (make-session-format-codec
                    :version 0
                    :decode-header (lambda (value)
                                     (declare (ignore value))
                                     (error "bad header"))
                    :create-decoder (lambda (value recovery)
                                      (declare (ignore value recovery))
                                      (error "bad body"))))
         (current (catalog (edge) 1 refusing)))
    (let ((result (session-format-catalog-read-header current +old-header+)))
      (is (eq :malformed (getf result :status)))
      (is (equal "bad header" (getf result :reason))))
    (is (signalled-with "bad body" (lambda () (restore current))))
    (is (signalled-with "newer" (lambda () (restore current (list :version 2))))))

  (let* ((non-error (catalog (edge) 1 (make-session-format-codec
                                       :version 0
                                       :decode-header (lambda (value)
                                                        (declare (ignore value))
                                                        (error "non-Error header failure"))
                                       :create-decoder (lambda (value recovery)
                                                         (declare (ignore value recovery))
                                                         (error "unreachable"))))))
    (let ((result (session-format-catalog-read-header non-error +old-header+)))
      (is (eq :malformed (getf result :status)))
      (is (equal "non-Error header failure" (getf result :reason))))))

(test classifies-migrated-header-refusals-as-unsupported-and-current-corruption-as-malformed
  (let ((unsupported (catalog (edge :validate-target-header
                                    (lambda (header)
                                      (declare (ignore header))
                                      (error "target header lacks marker"))))))
    (let ((result (session-format-catalog-read-header unsupported +old-header+)))
      (is (eq :unsupported (getf result :status)))
      (is (search "target header lacks marker" (getf result :reason)))))

  (let ((malformed (catalog (edge) 1 (codec 0) (current-encoder)
                            (lambda (header)
                              (declare (ignore header))
                              (error "current header is corrupt")))))
    (let ((result (session-format-catalog-read-header malformed (with-version +old-header+ 1))))
      (is (eq :malformed (getf result :status)))
      (is (equal "current header is corrupt" (getf result :reason))))))

(test enforces-decoder-stage-and-restorer-lifecycle-results
  ;; A stage that declares one cut and answers another.
  (let* ((changed-cut (edge :create-stage
                            (lambda (input)
                              (declare (ignore input))
                              (identity-migration-stage
                               1
                               :finish (lambda (sink) (declare (ignore sink)) 0)))))
         (restore (restore (catalog changed-cut 1 (codec 0 1)) (with-seeded +old-header+))))
    (is (signalled-with "changed its predeclared inherited cut"
                        (lambda () (session-format-restore-finish restore)))))

  ;; A stage that emits a trailing item and answers the cut it declared.
  (let* ((trailing (edge :create-stage
                         (lambda (input)
                           (declare (ignore input))
                           (identity-migration-stage
                            0
                            :transform-event (lambda (event sink)
                                               (declare (ignore event sink))
                                               nil)
                            :transform-run (lambda (run sink)
                                             (declare (ignore run sink))
                                             nil)
                            :finish (lambda (sink) (emit-event sink +event+) 0)))))
         (restore (restore (catalog trailing))))
    (is (same (vector +event+) (getf (session-format-restore-finish restore) :events))))

  ;; A restorer that answers a version this build does not write.
  (let ((restore (restore (catalog (edge) 0))))
    (is (signalled-with "returned v0" (lambda () (session-format-restore-finish restore)))))

  ;; A decoder that declares one cut and answers another.
  (let* ((changed (make-session-format-codec
                   :version 0
                   :decode-header #'identity
                   :create-decoder (lambda (value recovery)
                                     (declare (ignore recovery))
                                     (make-session-format-artifact-decoder
                                      :header value
                                      :header-inherited-event-count 0
                                      :decode-row (lambda (row sink)
                                                    (declare (ignore row sink))
                                                    nil)
                                      :finish (lambda (sink) (declare (ignore sink)) 1)))))
         (restore (restore (catalog (edge) 1 changed))))
    (is (signalled-with "decoder changed its predeclared inherited cut"
                        (lambda () (session-format-restore-finish restore)))))

  ;; A decoder that derives its cut at EOF, so there is nothing to disagree with.
  (let* ((deferred (make-session-format-codec
                    :version 0
                    :decode-header #'identity
                    :create-decoder (lambda (value recovery)
                                      (declare (ignore recovery))
                                      (make-session-format-artifact-decoder
                                       :header value
                                       :decode-row (lambda (row sink)
                                                     (declare (ignore row sink))
                                                     nil)
                                       :finish (lambda (sink) (declare (ignore sink)) 0)))))
         (restore (restore (catalog (edge) 1 deferred))))
    (is (eql 0 (getf (session-format-restore-finish restore) :inherited-event-count)))))

(test expands-an-unhandled-compact-run-without-an-intermediate-array
  (let* ((run (make-session-format-event-run
               :run-type "test-run"
               :first-seq 0
               :event-count 1
               :expand (lambda () (list +event+))))
         (source (make-session-format-codec
                  :version 0
                  :decode-header #'identity
                  :create-decoder (lambda (value recovery)
                                    (declare (ignore recovery))
                                    (make-session-format-artifact-decoder
                                     :header value
                                     :header-inherited-event-count 0
                                     :decode-row (lambda (row sink)
                                                   (declare (ignore row))
                                                   (emit-run sink run))
                                     :finish (lambda (sink) (declare (ignore sink)) 0)))))
         (restore (restore (catalog (edge) 1 source))))
    (session-format-restore-decode-row restore (list :row 1))
    (is (same (vector +event+) (getf (session-format-restore-finish restore) :events)))))
