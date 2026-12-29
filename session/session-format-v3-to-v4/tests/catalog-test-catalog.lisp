;;;; catalog.lisp --- the composed catalog cases
;;;;
;;;; Port of tests/catalog.spec.ts, the twelve cases of the headline `describe'.
;;;; The upstream system/message identity literal is checked by prefix and shape;
;;;; see `suite.lisp' for why.

(in-package #:eikonal.harness.session.session-format-catalog/tests)

(in-suite catalog-suite)

(defun ptc-message (id &optional (plugin "tools-code-mode"))
  "One user message from PLUGIN, the released code-mode or PTC vocabulary."
  (list :id id :role :user
        :source (list :kind :plugin :plugin plugin)
        :content (vector (list :type :text
                               :text "tool/code-dispatch-start tools-code-mode tools-ptc"))))

(defun v4-ptc-message (id)
  "One native V4 user message from the PTC producer.

The released plugin wrapper is lifted to `:KIND :PTC-MODE' by the v3-to-v4
migration, so an expected migrated event states the producer kind itself."
  (list :id id :role :user
        :source (list :kind :ptc-mode)
        :content (vector (list :type :text
                               :text "tool/code-dispatch-start tools-code-mode tools-ptc"))))

;;; ---------------------------------------------------------------------------
;;; The catalog's surface and chain
;;; ---------------------------------------------------------------------------

(test supplies-every-required-current-message-interpreter-and-validates-its-durable-references
  (is (same (sort (map 'list #'message-projection-type +current-session-message-projections+)
                  #'string< :key #'symbol-name)
            (sort (copy-list +message-projection-event-types+) #'string< :key #'symbol-name)))
  (let* ((session (session-create "projection-catalog")))
    (session-append session :user/message
                    (create-user-message (vector (list :type :text :text "no image"))
                                         (list :kind :user))
                    :surface-op :append)
    (let* ((header (append (copy-list (session-header session)) (list :delegation-depth 0)))
           (events (concatenate 'vector
                                (session-events session 0 nil :decode nil)
                                (vector (event :image/offload 1 0
                                               (list :targets
                                                     (vector (list :seq 0
                                                                   :image-indexes (vector 0))))))))
           (artifact (list :header header :inherited-event-count 0 :events events)))
      (is (raised-with "image index 0 does not exist"
                       (lambda () (validate-installed-current-session-artifact artifact)))))))

(test statically-owns-the-complete-adjacent-v0-to-v3-chain
  (let ((header (list :type :session :version 0 :id "catalog" :created-at 1
                      :seed-length 0 :delegation-depth 0)))
    (is (eql 5 (session-format-catalog-current-version (catalog))))
    (is (same (list :status :migration-required :stored-version 0 :target-version 5
                    :header (list :version 5 :id "catalog" :created-at 1
                                  :is-seeded t :delegation-depth 0))
              (session-format-catalog-read-header (catalog) header)))
    (let ((restore (restore-of (with-version header 1))))
      (session-format-restore-decode-row restore (event :turn/start 0 2 (list :turn 1)))
      (let ((result (session-format-restore-finish restore)))
        (is (eql 5 (getf (getf result :header) :version)))
        (is (equal "catalog" (getf (getf result :header) :id)))))))

(test restores-the-installed-current-vocabulary-without-freezing-ordinary-payload-additions
  (let ((header (list :type :session :version 5 :id "current-growth" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (flet ((run-rows (rows)
             (let ((restore (restore-of header)))
               (feed restore rows)
               (session-format-restore-finish restore))))
      (let ((extended (run-rows (list (event :turn/start 0 1 (list :turn 1 :post-release-member t))))))
        (is (same (vector (event :turn/start 0 1 (list :turn 1 :post-release-member t)))
                  (getf extended :events))))
      (is (raised-with "unknown event type"
                       (lambda () (run-rows (list (event :ordinary/not-installed 0 1 "future"))))))
      (let ((extension (run-rows (list (event :ordinary/external 0 1 'null :ignorable t)))))
        (is (same (vector (event :ordinary/external 0 1 'null :ignorable t))
                  (getf extension :events)))))))

;;; ---------------------------------------------------------------------------
;;; The chain's seed and head handling
;;; ---------------------------------------------------------------------------

(test restores-empty-and-non-empty-inherited-prefixes-through-every-adjacent-edge
  (dolist (version '(0 1))
    (dolist (seed-length '(0 1))
      (let* ((source-header (list :type :session :version version :id "seed-chain" :created-at 1
                                  :parent-session "parent" :seed-length seed-length
                                  :delegation-depth 0))
             (restore (restore-of source-header)))
        (when (plusp seed-length)
          (session-format-restore-decode-row restore
                                             (event :feedback/record 0 1 (list :text "inherited"))))
        (let* ((artifact (session-format-restore-finish restore))
               (events (getf artifact :events)))
          (is (eql 5 (getf (getf artifact :header) :version)))
          (is (eql seed-length (getf artifact :inherited-event-count)))
          (is (same (event :session/end-seed seed-length 1 (list :inherited t))
                    (aref events (1- (length events)))))
          (is (eql version (getf source-header :version))))))))

(test inserts-the-v3-system-head-and-remaps-the-inherited-cut
  (dolist (is-seeded '(nil t))
    (let* ((header (list :type :session :version 2 :id "v2-identity" :created-at 1
                         :is-seeded is-seeded :delegation-depth 0))
           (rows (append (list (event :turn/start 0 1 (list :turn 1))
                               (event :step/start 1 2 (list :turn 1 :step 1))
                               (event :feedback/record 2 3 (list :text "unchanged")))
                         (when is-seeded
                           (list (event :session/end-seed 3 4 (list :inherited t))))))
           (before (json-stringify (list :header header :rows (coerce rows 'vector))))
           (restore (restore-of header)))
      (feed restore rows)
      (let* ((artifact (session-format-restore-finish restore))
             (events (getf artifact :events)))
        (is (same (list :version 5 :id "v2-identity" :created-at 1
                        :is-seeded is-seeded :delegation-depth 0)
                  (getf artifact :header)))
        (is (eql (if is-seeded 4 0) (getf artifact :inherited-event-count)))
        (is (same (event :turn/start 0 1 (list :turn 1)) (aref events 0)))
        (is (same (event :step/start 1 2 (list :turn 1 :step 1)) (aref events 1)))
        (let* ((system (aref events 2))
               (data (getf system :data))
               (message (getf data :message))
               (id (getf message :id)))
          (is (eq :system/message (getf system :type)))
          (is (eql 2 (getf system :seq)))
          (is (eql 2 (getf system :time)))
          (is (eq :append (getf system :surface-op)))
          (is (eql 1 (getf data :turn)))
          (is (eql 1 (getf data :step)))
          (is (eq :system (getf message :role)))
          (is (same (list :kind :system-prompt)
                    (getf message :source)))
          (is (same (vector) (getf message :content)))
          (is (and (stringp id)
                   (eql 0 (search "v2-to-v3-system-" id))
                   (= 32 (length (subseq id 16))))))
        (is (same (event :feedback/record 3 3 (list :text "unchanged")) (aref events 3)))
        (if is-seeded
            (is (same (event :session/end-seed 4 4 (list :inherited t)) (aref events 4)))
            (is (eql 4 (length events))))
        (is (equal before (json-stringify (list :header header :rows (coerce rows 'vector)))))))))

;;; ---------------------------------------------------------------------------
;;; Vocabulary refusals
;;; ---------------------------------------------------------------------------

(test refuses-unclassified-ignorable-v2-events
  (let* ((header (list :type :session :version 2 :id "v2-unknown" :created-at 1
                       :is-seeded nil :delegation-depth 0))
         (row (event :external/event 0 1 (list :extra (vector "unchanged")) :ignorable t))
         (before (json-stringify (list :header header :row row))))
    (dolist (validation '(:current :transformed))
      (let ((restore (restore-of header validation)))
        (is (raised-with "cannot safely transform unclassified event external/event"
                         (lambda () (session-format-restore-decode-row restore row))))))
    (is (equal before (json-stringify (list :header header :row row))))))

; NOTE: this case compares with EQUALP rather than the suite's deep-equal-json:
;; the events are built by one helper in one order, so structural equality is
;; exact here, and deep-equal-json still refuses a two-element array elsewhere.
(test migrates-frozen-ptc-records-and-reopens-the-current-representation
  (dolist (version '(0 1 2))
    (let* ((source-header
             (append (list :type :session :version version :id "tools-code-mode:session"
                           :created-at 1 :delegation-depth 0)
                     (when (= version 2) (list :is-seeded nil))))
           (old-id "tools-code-mode:message")
           (new-id "tools-ptc:message")
           (root-id "tools-code-mode:root")
           (child-id "tools-code-mode:child")
           (dispatch (list :root-call-id root-id :parent-call-id root-id :sub-call-id child-id
                           :name "read"
                           :arguments (list :text "tools-code-mode"
                                            :nested (list :type "tool/code-dispatch"))))
           (rows (list
                  (event :turn/start 0 10 (list :turn 1))
                  (event :step/start 1 10 (list :turn 1 :step 1))
                  (event :user/message 2 11 (ptc-message old-id) :surface-op :append)
                  (event :user/message 3 12 (ptc-message new-id) :surface-op :append)
                  (event :agent/inbox/spliced 4 13
                         (list :target :next-turn :start 0
                               :inserted (vector (ptc-message old-id) (ptc-message new-id))))
                  (event :tool/code-dispatch-start 5 14 dispatch)
                  (event :tool/code-dispatch 6 15
                         (append dispatch (list :is-error nil
                                                :content (vector (list :type :text
                                                                       :text child-id)))))
                  (event :user/message 7 16 (ptc-message "tools-code-mode:replacement")
                         :source-event-seqs (vector 2 3)
                         :surface-op (list :op :replace :start 2 :end 3))
                  (event :step/end 8 17 (list :turn 1 :step 1))
                  (event :turn/end 9 17 (list :turn 1 :reason (list :kind :completed)))))
           (before (json-stringify (list :header source-header :rows (coerce rows 'vector))))
           (restore (restore-of source-header)))
      (feed restore rows)
      (let* ((artifact (session-format-restore-finish restore))
             (events (getf artifact :events)))
        (is (same (list :version 5 :id "tools-code-mode:session" :created-at 1
                        :is-seeded nil :delegation-depth 0)
                  (getf artifact :header)))
        (is (eql 0 (getf artifact :inherited-event-count)))
        (is (same (nth 0 rows) (aref events 0)))
        (is (same (nth 1 rows) (aref events 1)))
        (is (eq :system/message (getf (aref events 2) :type)))
        (is (eql 2 (getf (aref events 2) :seq)))
        (is (same (with-seq-and-data (nth 2 rows) 3 (v4-ptc-message old-id))
                  (aref events 3)))
        (is (same (with-seq-and-data (nth 3 rows) 4 (v4-ptc-message new-id))
                  (aref events 4)))
        (is (same (with-seq-and-data
                      (nth 4 rows) 5
                      (list :target :next-turn :start 0
                            :inserted (vector (v4-ptc-message old-id)
                                              (v4-ptc-message new-id))))
                  (aref events 5)))
        (is (same (with-type (with-seq (nth 5 rows) 6) :tool/ptc-dispatch-start)
                  (aref events 6)))
        (is (same (with-type (with-seq (nth 6 rows) 7) :tool/ptc-dispatch)
                  (aref events 7)))
        (is (same (let ((replacement (copy-list (nth 7 rows))))
                    (setf (getf replacement :seq) 8
                          (getf replacement :source-event-seqs) (vector 3 4)
                          (getf replacement :surface-op) (list :op :replace
                                                               :start-seq 3 :end-seq 4)
                          (getf replacement :data)
                          (v4-ptc-message "tools-code-mode:replacement"))
                    replacement)
                  (aref events 8)))
        (is (same (with-seq (nth 8 rows) 9) (aref events 9)))
        (is (same (with-seq (nth 9 rows) 10) (aref events 10)))
        (let* ((current-header (session-format-catalog-encode-current-header
                                (catalog) (getf artifact :header)
                                (getf artifact :inherited-event-count)))
               (current-rows (map 'vector
                                  (lambda (row)
                                    (session-format-catalog-encode-current-event (catalog) row))
                                  (getf artifact :events)))
               (encoded-before (json-stringify (list :header current-header
                                                     :rows current-rows)))
               (reopened (restore-of current-header)))
          (feed reopened current-rows)
          (is (artifacts-equal (session-format-restore-finish reopened) artifact))
          (is (equal before (json-stringify (list :header source-header
                                                  :rows (coerce rows 'vector)))))
          (is (equal encoded-before (json-stringify (list :header current-header
                                                          :rows current-rows)))))))))

(test rejects-native-v3-obsolete-required-tags-and-retains-ignorable-tags
  (let ((header (list :type :session :version 5 :id "native-ptc" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (dolist (validation '(:current :transformed))
      (dolist (type '(:tool/code-dispatch-start :tool/code-dispatch))
        ;; The native reader defers the vocabulary test to the finished artifact,
        ;; so the refusal lands at finish rather than at the first row.
        (is (raised-with "retired event type"
                         (lambda ()
                           (session-format-restore-decode-row
                            (restore-of header validation)
                            (event type 0 1 'null)))))
        (let* ((ignorable (event type 0 1
                                 (list :text "tools-code-mode"
                                       :source (list :kind :plugin :plugin "tools-code-mode"))
                                 :ignorable t))
               (accepted (restore-of header validation)))
          (session-format-restore-decode-row accepted ignorable)
          (is (same (vector ignorable) (getf (session-format-restore-finish accepted) :events))))))))

(test refuses-v3-dispatch-tag-collisions-in-v2-input
  (let ((header (list :type :session :version 2 :id "v2-collision" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (dolist (validation '(:current :transformed))
      (dolist (type '(:tool/ptc-dispatch-start :tool/ptc-dispatch))
        (dolist (ignorable '(nil t))
          (let ((restore (restore-of header validation))
                (row (append (event type 0 1 'null)
                             (when ignorable (list :ignorable t)))))
            (is (raised-with "ptc-dispatch"
                             (lambda () (session-format-restore-decode-row restore row))))))))))

(test renames-v2-owned-ignorable-dispatch-tags
  (let* ((header (list :type :session :version 2 :id "v2-owned" :created-at 1
                       :is-seeded nil :delegation-depth 0))
         (data (list :root-call-id "root" :parent-call-id "root" :sub-call-id "child"
                     :name "read" :arguments +empty-object+))
         (rows (list (event :turn/start 0 1 (list :turn 1))
                     (event :tool/code-dispatch-start 1 2 data :ignorable t)
                     (event :tool/code-dispatch 2 3
                            (append data (list :is-error nil :content (vector)))
                            :ignorable t))))
    (dolist (validation '(:current :transformed))
      (let ((restore (restore-of header validation)))
        (feed restore rows)
        (is (same (vector (nth 0 rows)
                          (with-type (nth 1 rows) :tool/ptc-dispatch-start)
                          (with-type (nth 2 rows) :tool/ptc-dispatch))
                  (getf (session-format-restore-finish restore) :events)))))))

(test refuses-a-v3-delivery-marker-in-v2-input
  (let ((header (list :type :session :version 2 :id "future-delivery" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (dolist (validation '(:current :transformed))
      (let ((restore (restore-of header validation)))
        (session-format-restore-decode-row restore (event :feedback/record 0 1 (list :text "unaccepted")))
        (is (raised-with "delivery marker claims target format v4"
                         (lambda ()
                           (session-format-restore-decode-row
                            restore
                            (event :session-log-deepseek/delivery-accepted 1 2
                                   (list :session-id "future-delivery" :through-seq 0
                                         :session-format-version 4)))
                           (session-format-restore-finish restore))))))))

(test migrates-v4-through-the-native-v5-edge
  (let* ((header (list :type :session :version 4 :id "v4-source" :created-at 1
                       :is-seeded t :delegation-depth 0))
         (rows (list (event :feedback/record 0 1 (list :text "inherited"))
                     (event :session/end-seed 1 2 (list :inherited t))
                     (event :feedback/record 2 3 (list :text "local"))))
         (restore (restore-of header)))
    (feed restore rows)
    (let ((artifact (session-format-restore-finish restore)))
      (is (eql 5 (getf (getf artifact :header) :version)))
      (is (eql 1 (getf artifact :inherited-event-count)))
      (is (same (coerce rows 'vector) (getf artifact :events))))))

(test refuses-a-v5-delivery-marker-in-v4-input
  (let ((header (list :type :session :version 4 :id "future-delivery" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (dolist (validation '(:current :transformed))
      (let ((restore (restore-of header validation)))
        (session-format-restore-decode-row restore
                                           (event :feedback/record 0 1 (list :text "unaccepted")))
        (is (raised-with "delivery marker claims target format v5"
                         (lambda ()
                           (session-format-restore-decode-row
                            restore
                            (event :session-log-deepseek/delivery-accepted 1 2
                                   (list :session-id "future-delivery" :through-seq 0
                                         :session-format-version 5)))
                           (session-format-restore-finish restore))))))))

(test keeps-a-v4-delivery-marker-in-v5-output
  (let* ((header (list :type :session :version 4 :id "v4-delivery" :created-at 1
                       :is-seeded nil :delegation-depth 0))
         (marker (event :session-log-deepseek/delivery-accepted 1 2
                        (list :session-id "v4-delivery" :through-seq 0
                              :session-format-version 4)))
         (restore (restore-of header)))
    (feed restore (list (event :feedback/record 0 1 (list :text "local")) marker))
    (let ((artifact (session-format-restore-finish restore)))
      (is (eql 5 (getf (getf artifact :header) :version)))
      (is (same marker (aref (getf artifact :events) 1))))))

(test validates-complete-relationships-after-streaming-migration
  (let ((stream (restore-of (list :type :session :version 1 :id "invalid-stream" :created-at 1
                                  :delegation-depth 0))))
    (session-format-restore-decode-row stream (event :step/start 0 2 (list :turn 1 :step 1)))
    (is (raised-with "open turn" (lambda () (session-format-restore-finish stream))))))
