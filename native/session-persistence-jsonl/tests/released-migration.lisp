;;;; released-migration.lisp --- content admission and released-version migration
;;;;
;;;; Ports `content-admission.spec.ts', `v2-ptc-migration.spec.ts',
;;;; `v2-system-migration.spec.ts', `multi-edge-publication.spec.ts' and
;;;; `migration-refusal.spec.ts', each over the JSONL plugin with the
;;;; uncompressed container.  Every fixture here is a literal released log built
;;;; from the port's own keyword vocabulary, exactly as the sibling
;;;; `session-format-v0-to-v1' / `-v1-to-v2' / `-v2-to-v3' suites build theirs, so
;;;; no JavaScript runtime and no new dependency is involved.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Only the uncompressed arm is ported
;;;;     Each spec is parameterized over `'none' | 'zstd'; the `'none' arm writes
;;;;     plain JSONL lines, which keeps these cases about the released fixtures
;;;;     rather than about the container, and the zstd arm is not ported.  The
;;;;     container-level cases those arms would add are in `tests/zstd.lisp'.
;;;;   Only the `read'/'write' arms that need no timing are ported
;;;;     `multi-edge-publication'`s 're-prepares populated history after source
;;;;     drift ...' triggers a source change through an injected `scheduler.yield'
;;;;     hook, which the synchronous port has no seam for; its durable outcome —
;;;;     a changed source makes publication fail and a retry re-prepares — is
;;;;     covered by `tests/generation.lisp'`s source-changed case.
;;;;   The generated system id is compared by shape, not by digest
;;;;     The original builds the `v2-to-v3-system-<sha256>' id inline; this port
;;;;     digests with MD5 (recorded in EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V2-TO-V3), so the
;;;;     case checks the `v2-to-v3-system-' prefix and the message rather than the
;;;;     exact hex.
;;;;   Derived-session assertions use this port's accessors
;;;;     `Session.fromRestore' is `SESSION-FROM-RESTORE', `deriveMessages' is
;;;;     `SESSION-DERIVE-MESSAGES', and `surface.nodes' is
;;;;     `SURFACE-MANAGER-NODES' on `SESSION-SURFACE'.  `snapshotEvents' and
;;;;     `eventAt' have no counterpart here, so a case that asserts them asserts
;;;;     the equivalent stored-event slice instead.

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

(defun v2-header (id &key seeded (created-at 1000) parent)
  "One released v2 physical header."
  (append (list :type :session :version 2 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)))

(defun v3-header (id &key seeded (created-at 1000) parent)
  "One current v3 physical header."
  ;; The released v3 generation keeps version 3: it is the edge's source, not the
  ;; current writer's output.
  (append (list :type :session :version 3 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)))

(defun v2-row (type seq time data)
  "One released v2 event row."
  (list :type type :seq seq :time time :data data))

(defun normalise-rows (rows)
  "ROWS with each row's sequence number and time assigned by position.

The original's `store' helper does the same, so a fixture never spells its own
cursors."
  (loop for row in rows
        for index from 0
        collect (put-key (put-key row :seq index) :time (+ 1001 index))))

(defun store-v2 (root id rows &key seeded (created-at 1000) parent)
  "Write ID's v2 generation under ROOT and answer its path."
  (let ((path (generation-log-path root nil id 2 :none)))
    (write-octets path (json-seq (cons (v2-header id :seeded seeded :created-at created-at :parent parent)
                                       (normalise-rows rows))))
    path))

(defun store-v3 (root id rows &key seeded)
  "Write ID's v3 generation under ROOT and answer its path."
  (let ((path (generation-log-path root nil id 3 :none)))
    (write-octets path (json-seq (cons (v3-header id :seeded seeded) (normalise-rows rows))))
    path))

(defun open-read-events (backend id)
  "Open ID for read, answer its header and events, and close."
  (let ((handle (session-persistence-open backend id :read)))
    (unwind-protect
         (list :header (session-handle-header handle)
               :inherited (session-handle-inherited-event-count handle)
               :events (session-handle-read-result-events (session-handle-read handle)))
      (session-handle-close handle))))

(defun event-types (events)
  "EVENTS' types as a vector."
  (map 'vector (lambda (event) (getf event :type)) events))

(defun event-seqs (events)
  "EVENTS' sequence numbers as a vector."
  (map 'vector (lambda (event) (getf event :seq)) events))

(defun text-block (&optional (text "Keep tool/code-dispatch and tools-code-mode literal. 图片"))
  "One text content block."
  (list :type :text :text text))

(defun unknown-block ()
  "A content block of a kind this build does not classify."
  (list :type :future-block :seq 2 :text "Do not discard this content."))

(defun v2-user-message (id &optional source)
  "One released user/message payload."
  (list :id id :role :user :content (vector (text-block)) :source (or source (list :kind :user))))

;;; ---------------------------------------------------------------------------
;;; content-admission.spec.ts
;;; ---------------------------------------------------------------------------

(defun content-prefix ()
  "The valid prefix every content carrier is appended to."
  (list (v2-row :turn/start 0 1001 (list :turn 1))
        (v2-row :step/start 1 1002 (list :turn 1 :step 1))
        (append (v2-row :user/message 2 1003 (v2-user-message "question"))
                (list :surface-op :append))))

(defun assistant (type stream)
  "One released assistant row carrying STREAM.

An `assistant/message' carries the assembled message and a surface operation; an
`assistant/attempt' carries only the stream."
  (append (v2-row type 0 0
                  (append (list :turn 1 :step 1 :stream stream)
                          (when (eq type :assistant/message)
                            (list :message (list :id "answer" :role :assistant
                                                 :content (vector (text-block))
                                                 :source (list :kind :model :provider "historical"
                                                               :model "historical-model"))))))
          (when (eq type :assistant/message) (list :surface-op :append))))

(defun block-stream (block start-block)
  "The chunk stream one assistant carrier embeds."
  (vector (list :type :chunk :time 1001
                :chunk (list :type :block-start :index 0
                             :block-type (if start-block (getf block :type) :text)))
          (list :type :text-chunks :time0 1002 :index 0 :dt (vector) :texts (vector "keep"))
          (list :type :chunk :time 1003
                :chunk (list :type :block-end :index 0
                             :block (if start-block (text-block) block)))
          (list :type :chunk :time 1004
                :chunk (list :type :finish :reason (list :kind :stop)))))

(defun content-carriers ()
  "The `content-admission' carriers, each a plist of :NAME :ROWS :TARGET-TYPE."
  (let ((compaction (list :compaction-id "compact-1" :summary (vector (text-block))
                          :raw-output (vector (text-block)) :llm-stream-call t
                          :shadowed-range (list :start 2 :end 2) :shadowed-seqs (vector 2)
                          :shadowed-token-count 7 :provider "historical" :model "historical-model"))
        (tool-call (list :type :tool-call :id "root-call" :name "run_code"
                         :arguments "{\"code\":\"return tools.read({})\"}"))
        (dispatch (list :root-call-id "root-call" :parent-call-id "root-call" :sub-call-id "read-call"
                        :name "read" :arguments (list :file-path "audit.txt"))))
    (append
     (list
     (list :name "team-queued" :rows
           (lambda (block)
             (append (content-prefix)
                     (list (v2-row :team/message/queued 0 0
                                   (list :version 1 :team-id "team-1"
                                         :message (list :id "queued-1" :sender-id "lead"
                                                        :sender-name "lead" :target-id "worker"
                                                        :delivery :quiet
                                                        :content (vector block))))))))
     (list :name "compaction-summary" :rows
           (lambda (block)
             (append (content-prefix)
                     (list (v2-row :step/end 0 0 (list :turn 1 :step 1))
                           (v2-row :compaction/start 0 0 (list :compaction-id "compact-1" :turn 1))
                           (v2-row :compaction/summary 0 0 (put-key compaction :summary (vector block)))))))
     (list :name "compaction-raw-output" :rows
           (lambda (block)
             (append (content-prefix)
                     (list (v2-row :step/end 0 0 (list :turn 1 :step 1))
                           (v2-row :compaction/start 0 0 (list :compaction-id "compact-1" :turn 1))
                           (v2-row :compaction/summary 0 0 (put-key compaction :raw-output (vector block)))))))
     (list :name "ptc-dispatch" :target-type :tool/ptc-dispatch :rows
           (lambda (block)
             (append (content-prefix)
                     (list (append (v2-row :assistant/message 0 0
                                           (list :turn 1 :step 1
                                                 :message (list :id "calling-assistant" :role :assistant
                                                                :content (vector tool-call)
                                                                :source (list :kind :model :provider "historical"
                                                                              :model "historical-model"))
                                                 :stream (vector (list :type :tool-call-chunks :time0 1003
                                                                       :index 0 :id (getf tool-call :id)
                                                                       :name (getf tool-call :name)
                                                                       :dt (vector)
                                                                       :args (vector (getf tool-call :arguments)))
                                                                 (list :type :chunk :time 1004
                                                                       :chunk (list :type :finish
                                                                                    :reason (list :kind :tool-calls))))))
                                 (list :surface-op :append))
                           (v2-row :tool/call 0 0 (list :turn 1 :step 1 :call-id (getf tool-call :id)
                                                        :name (getf tool-call :name)
                                                        :arguments (getf tool-call :arguments)))
                           (v2-row :tool/code-dispatch-start 0 0 dispatch)
                           (v2-row :tool/code-dispatch 0 0
                                   (append dispatch (list :is-error nil :content (vector block)))))))))
     (loop for type in '(:assistant/message :assistant/attempt)
           append (loop for start-block in '(t nil)
                        collect (list :name (format nil "~(~a~)-~a" type (if start-block "block-start" "block-end"))
                                      :rows (lambda (block)
                                              (append (content-prefix)
                                                      (list (assistant type (block-stream block start-block)))))))))))

(test content-admission-refuses-unclassified-content-without-mutating-the-source
  (dolist (carrier (content-carriers))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id (format nil "content-~a" (getf carrier :name)))
           (rows (funcall (getf carrier :rows) (unknown-block)))
           (path (store-v2 root id rows))
           (before (file-octets path)))
      (dolist (access '(:read :write))
        (let ((failure (signalled-condition (lambda () (session-persistence-open backend id access)))))
          (is (typep failure 'session-format-unsupported-error))
          (is (search "unclassified message content kind" (princ-to-string failure)))
          (is (search "source v2 artifact remains unchanged" (princ-to-string failure)))
          (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure)))))
      (is (equalp before (file-octets path)))
      (is (not (exists-p (generation-log-path root nil id +session-format-version+ :none))))
      (fixture-dispose f))))

(test content-admission-preserves-admitted-content-on-read-and-publication
  (dolist (carrier (content-carriers))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id (format nil "content-~a" (getf carrier :name)))
           (rows (funcall (getf carrier :rows) (text-block)))
           (path (store-v2 root id rows))
           (before (file-octets path))
           (successor (generation-log-path root nil id +session-format-version+ :none))
           (read (open-read-events backend id)))
      (is (eql +session-format-version+ (getf (getf read :header) :version)))
      ;; The generated system head is inserted after the first two rows.
      (is (same #(:turn/start :step/start :system/message)
                (subseq (event-types (getf read :events)) 0 3)))
      (let* ((events (getf read :events))
             (tail-type (getf (first (last (coerce rows 'list))) :type))
             (expected (cond ((member tail-type '(:tool/code-dispatch-start) :test #'eq)
                              :tool/ptc-dispatch-start)
                             ((eq tail-type :tool/code-dispatch) :tool/ptc-dispatch)
                             (t tail-type))))
        (declare (ignore tail-type))
        (is (eq expected (getf (aref events (1- (length events))) :type))))
      ;; A read never publishes the successor.
      (is (equalp before (file-octets path)))
      (is (not (exists-p successor)))
      ;; A write open publishes V3 beside the unchanged V2 source.
      (let ((writer (session-persistence-open backend id :write)))
        (is (same (getf read :events) (session-handle-read-result-events (session-handle-read writer))))
        (session-handle-flush writer)
        (session-handle-close writer))
      (is (equalp before (file-octets path)))
      (is (exists-p successor))
      (let ((published (scan-log (file-octets successor))))
        (is (same (getf read :events) (session-log-scan-events published))))
      (fixture-dispose f))))

;;; ---------------------------------------------------------------------------
;;; migration-refusal.spec.ts
;;; ---------------------------------------------------------------------------

(defun refusal-prefix ()
  "The valid v2 prefix the refused tails follow."
  (list (v2-row :turn/start 0 1001 (list :turn 1))
        (v2-row :step/start 1 1002 (list :turn 1 :step 1))
        (append (v2-row :user/message 2 1003 (v2-user-message "question")) (list :surface-op :append))
        (append (v2-row :request/header 3 1004
                        (list :header (list :config (list :provider "historical" :model "historical-model")
                                            :system "Inspect the durable audit.")
                              :reason "initial")))))

(defun ptc-refusal-row (type ignorable)
  "One released PTC row the v2-to-v3 edge refuses."
  (let ((dispatch (list :root-call-id "root-call" :parent-call-id "root-call"
                        :sub-call-id "read-call" :name "read"
                        :arguments (list :file-path "migration-audit.txt"))))
    (append (v2-row type 0 0 (if (ends-with-p (string-downcase (string type)) "-start")
                                 dispatch
                                 (append dispatch (list :is-error nil
                                                        :content (vector (text-block "Audit is intact."))))))
            (when ignorable (list :ignorable t)))))

(test migration-refusal-preserves-a-v2-generation-whose-tail-the-edge-refuses
  (dolist (tail (append (loop for type in '(:tool/ptc-dispatch-start :tool/ptc-dispatch)
                              append (loop for ignorable in '(nil t)
                                           collect (list :name (format nil "~a ~a" type ignorable)
                                                         :row (ptc-refusal-row type ignorable)
                                                         :diagnostic "cannot safely transform unclassified")))
                        (list (list :name "delivery-claims-v3" :diagnostic "delivery marker claims target format v3"
                                    :row (v2-row :session-log-deepseek/delivery-accepted 0 0
                                                 (list :session-id "migration-refusal" :through-seq 3
                                                       :session-format-version 3))))))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id "migration-refusal")
           (path (store-v2 root id (append (refusal-prefix) (list (getf tail :row)))))
           (before (file-octets path)))
      (dolist (access '(:read :write))
        (let ((failure (signalled-condition (lambda () (session-persistence-open backend id access)))))
          (is (typep failure 'session-format-unsupported-error))
          (is (search (getf tail :diagnostic) (princ-to-string failure)))
          (is (search "source v2 artifact remains unchanged" (princ-to-string failure)))))
      (is (equalp before (file-octets path)))
      (dolist (compression '(:none :zstd))
        (is (not (exists-p (generation-log-path root nil id +session-format-version+ compression)))))
      (fixture-dispose f))))

(defun native-refusal-prefix ()
  "The valid native v3 prefix a refused tail follows."
  (list (v2-row :turn/start 0 1001 (list :turn 1))
        (v2-row :step/start 1 1002 (list :turn 1 :step 1))
        (append (v2-row :system/message 2 1003
                        (list :turn 1 :step 1
                              :message (list :id "native-system" :role :system
                                             :source (list :kind :plugin
                                                           :plugin "@deepseek-ai/dsh-system-prompt")
                                             :content (vector (text-block "Inspect the durable audit.")))))
                (list :surface-op :append))
        (append (v2-row :user/message 3 1004 (v2-user-message "question")) (list :surface-op :append))
        (append (v2-row :request/header 4 1005
                        (list :header (list :config (list :provider "historical" :model "historical-model"))
                              :reason "initial")))))

(test migration-refusal-refuses-a-native-v3-tail-instead-of-falling-back-to-v2
  (dolist (tail (list (list :name "code-dispatch-start" :diagnostic "unknown event type"
                            :row (ptc-refusal-row :tool/code-dispatch-start nil))
                      (list :name "code-dispatch" :diagnostic "unknown event type"
                            :row (ptc-refusal-row :tool/code-dispatch nil))
                      (list :name "retired-header-system" :diagnostic "rejects retired header.system"
                            :row (append (v2-row :request/header 0 0
                                                 (list :header (list :config (list :provider "historical"
                                                                                   :model "historical-model")
                                                                     :system "This prompt must not be discarded.")
                                                       :reason "change")))
                                         '())))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id "migration-refusal-native"))
      ;; A readable lower V2 generation stays readable and unpublished.
      (let* ((lower (store-v2 root id (refusal-prefix)))
             (lower-before (file-octets lower)))
        (let ((read (open-read-events backend id)))
          (is (eql +session-format-version+ (getf (getf read :header) :version)))
          (is (find :system/message (event-types (getf read :events)))))
        (is (equalp lower-before (file-octets lower))))
      ;; The refused native V3 tail is refused for both accesses, byte-for-byte.
      (let* ((path (store-v3 root id (append (native-refusal-prefix) (list (getf tail :row)))))
             (before (file-octets path)))
        (dolist (access '(:read :write))
          (let ((failure (signalled-condition (lambda () (session-persistence-open backend id access)))))
            (is (typep failure 'session-format-unsupported-error))
            (is (search (getf tail :diagnostic) (princ-to-string failure)))
            (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure)))))
        (is (equalp before (file-octets path))))
      (fixture-dispose f))))

;;; ---------------------------------------------------------------------------
;;; v2-system-migration.spec.ts
;;; ---------------------------------------------------------------------------

(defun system-migration-rows ()
  "The four-request v2 system chronology."
  (list (v2-row :turn/start 0 10 (list :turn 1))
        (v2-row :step/start 1 11 (list :turn 1 :step 1))
        (append (v2-row :user/message 2 12 (v2-user-message "question")) (list :surface-op :append))
        (v2-row :request/header 3 13 (list :header (list :config (list :provider "mock" :model "mock")
                                                         :system "initial") :reason "change"))
        (v2-row :request/header 4 14 (list :header (list :config (list :provider "mock" :model "mock")
                                                         :system "changed") :reason "change"))
        (v2-row :request/header 5 15 (list :header (list :config (list :provider "mock" :model "mock"))
                                           :reason "change"))
        (v2-row :step/end 6 16 (list :turn 1 :step 1))
        (v2-row :turn/end 7 17 (list :turn 1 :reason (list :kind :completed)))))

(test v2-system-migration-prepares-prompts-and-clear-then-publishes-v3
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (id "v2-system-migration")
         (path (store-v2 root id (system-migration-rows)))
         (before (file-octets path))
         (read (open-read-events backend id)))
    (is (eql +session-format-version+ (getf (getf read :header) :version)))
    ;; The generated system head and the three prompt replacements.
    (is (same #(:turn/start :step/start :system/message :user/message :system/message
                :request/header :system/message :request/header :system/message :request/header
                :step/end :turn/end)
              (event-types (getf read :events))))
    (is (same #(0 1 2 3 4 5 6 7 8 9 10 11) (event-seqs (getf read :events))))
    (is (equalp before (file-octets path)))
    (is (not (exists-p (generation-log-path root nil id +session-format-version+ :none))))
    ;; A write open publishes the V3 successor without replacing V2.
    (let ((writer (session-persistence-open backend id :write)))
      (is (same (getf read :events) (session-handle-read-result-events (session-handle-read writer))))
      (session-handle-flush writer)
      (session-handle-close writer))
    (is (equalp before (file-octets path)))
    (let* ((successor (generation-log-path root nil id +session-format-version+ :none))
           (published (scan-log (file-octets successor))))
      (is (same (getf read :events) (session-log-scan-events published))))
    (fixture-dispose f)))

(test v2-system-migration-remaps-references-and-keeps-the-inherited-cut
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (id "v2-system-remap")
         (rows (list (v2-row :turn/start 0 10 (list :turn 1))
                     (v2-row :step/start 1 11 (list :turn 1 :step 1))
                     (append (v2-row :user/message 2 12 (v2-user-message "a")) (list :surface-op :append))
                     (v2-row :request/header 3 13 (list :header (list :config (list :provider "mock" :model "mock")
                                                                     :system "seed prompt") :reason "change"))
                     (append (v2-row :user/message 4 14 (v2-user-message "b")) (list :surface-op :append))
                     (v2-row :compaction/prune 5 15 (list :shadowed-range (list :start 2 :end 4)
                                                          :shadowed-seqs (vector 2 4) :shadowed-token-count 20))
                     (append (v2-row :user/message 6 16 (v2-user-message "summary"))
                             (list :surface-op (list :op :replace :start 2 :end 4)
                                   :source-event-seqs (vector 2 4)))
                     (v2-row :command/run 7 17 (list :command-id "command" :name "test" :source (list :kind :user)))
                     (v2-row :command/done 8 18 (list :command-id "command" :kind :success :source-event-seq 6))
                     (v2-row :session/title 9 19 (list :title "title" :message-seqs (vector 2 4)
                                                       :source (list :kind :fallback)))
                     (v2-row :step/end 10 20 (list :turn 1 :step 1))
                     (v2-row :turn/end 11 21 (list :turn 1 :reason (list :kind :completed)))
                     (v2-row :session/end-seed 12 22 (list :inherited t))))
         (path (store-v2 root id rows :seeded t :parent "parent"))
         (before (file-octets path))
         (read (open-read-events backend id))
         (events (getf read :events)))
    (is (eql 14 (getf read :inherited)))
    ;; References are remapped to the shifted successor positions.
    (is (eq :compaction/prune (getf (aref events 7) :type)))
    (is (same #(3 6) (getf (getf (aref events 7) :data) :shadowed-seqs)))
    (is (same #(3 6) (getf (aref events 8) :source-event-seqs)))
    (is (eql 8 (getf (getf (aref events 10) :data) :source-event-seq)))
    (is (same #(3 6) (getf (getf (aref events 11) :data) :message-seqs)))
    (is (eq :session/end-seed (getf (aref events 14) :type)))
    (is (eq t (getf (getf (aref events 14) :data) :inherited)))
    (is (equalp before (file-octets path)))
    (is (not (exists-p (generation-log-path root nil id +session-format-version+ :none))))
    (fixture-dispose f)))

(test v2-system-migration-refuses-a-pre-step-message-without-falling-back
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (id "v2-pre-step")
         (source (store-v2 root id (list (v2-row :turn/start 0 10 (list :turn 1))
                                         (append (v2-row :user/message 1 11 (v2-user-message "too early"))
                                                 (list :surface-op :append))
                                         (v2-row :step/start 2 12 (list :turn 1 :step 1))
                                         (v2-row :request/header 3 13
                                                 (list :header (list :config (list :provider "mock" :model "mock")
                                                                     :system "cannot reorder")
                                                       :reason "change")))))
         (lower (generation-log-path root nil id 1 :none)))
    (write-octets lower (json-seq (list (list :type :session :version 1 :id id :created-at 1
                                              :delegation-depth 0))))
    (let ((original (file-octets source)) (lower-before (file-octets lower)))
      (dolist (access '(:read :write))
        (let ((failure (signalled-condition (lambda () (session-persistence-open backend id access)))))
          (is (typep failure 'session-format-unsupported-error))
          (is (search "before first step" (princ-to-string failure)))
          (is (search "source v2 artifact remains unchanged" (princ-to-string failure)))))
      (is (equalp original (file-octets source)))
      (is (equalp lower-before (file-octets lower)))
      (is (equal '("session.v1.jsonl" "session.v2.jsonl")
                 (sort (loop for name in (entry-names (path-dirname source))
                             when (ends-with-p name ".jsonl") collect name)
                       #'string<))))
    (fixture-dispose f)))

;;; ---------------------------------------------------------------------------
;;; v2-ptc-migration.spec.ts
;;; ---------------------------------------------------------------------------

(defun ptc-migration-rows ()
  "The released v2 PTC log: literal rows independent of the current vocabulary."
  (let* ((tool-call (list :type :tool-call :id "tools-code-mode:root-call" :name "run_code"
                          :arguments "{\"code\":\"return tools.read_image(input)\"}"))
         (image-message (list :id "tools-code-mode:root-call:image-context" :role :user
                              :source (list :kind :plugin :plugin "tools-code-mode"
                                            :form :notice :summary "Image from tools-code-mode")
                              :content (vector (text-block "Image from tools-code-mode")
                                               (list :type :image
                                                     :attachment (list :attachment-id "tools-code-mode:image"
                                                                       :media-type "image/png" :bytes 68
                                                                       :width 1 :height 1
                                                                       :name "tools-code-mode.png")))))
         (dispatch (list :root-call-id "tools-code-mode:root-call"
                         :parent-call-id "tools-code-mode:root-call"
                         :sub-call-id "tools-code-mode:child-call" :name "read_image"
                         :arguments (list :path "tools-code-mode.png"))))
    (list (v2-row :turn/start 0 1001 (list :turn 1))
          (v2-row :step/start 1 1002 (list :turn 1 :step 1))
          (append (v2-row :user/message 2 1003
                          (list :id "tools-code-mode:user" :role :user
                                :source (list :kind :user) :content (vector (text-block))))
                  (list :surface-op :append))
          (append (v2-row :assistant/message 3 1005
                          (list :turn 1 :step 1
                                :message (list :id "tools-code-mode:assistant" :role :assistant
                                               :content (vector tool-call)
                                               :source (list :kind :model :provider "historical"
                                                             :model "historical-model"))
                                :stream (vector (list :type :tool-call-chunks :time0 1004 :index 0
                                                      :id (getf tool-call :id) :name (getf tool-call :name)
                                                      :dt (vector) :args (vector (getf tool-call :arguments)))
                                                (list :type :chunk :time 1005
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :tool-calls))))))
                  (list :surface-op :append))
          (v2-row :tool/call 4 1006 (list :turn 1 :step 1 :call-id (getf tool-call :id)
                                          :name (getf tool-call :name) :arguments (getf tool-call :arguments)))
          (v2-row :tool/code-dispatch-start 5 1007 dispatch)
          (v2-row :tool/code-dispatch 6 1008 (append dispatch (list :is-error nil
                                                                    :content (getf image-message :content))))
          (append (v2-row :tool/result 7 1009
                          (list :turn 1 :step 1
                                :message (list :id "tools-code-mode:result" :role :user
                                               :source (list :kind :tool :call-id (getf tool-call :id))
                                               :content (vector (list :type :tool-result
                                                                      :tool-call-id (getf tool-call :id)
                                                                      :is-error nil
                                                                      :content (vector (text-block "image attached")))))))
                  (list :surface-op :append))
          (v2-row :agent/inbox/spliced 8 1010 (list :target :next-step :start 0 :removed-count 0
                                                    :inserted (vector image-message)))
          (append (v2-row :user/message 9 1011 image-message) (list :surface-op :append))
          (v2-row :session/title-llm-request 10 1012
                  (list :title-provider "tools-code-mode:title" :message-seqs (vector 2)
                        :route (list :provider "historical" :model "historical-model")
                        :system "Keep tools-code-mode literal." :max-tokens 32
                        :messages (vector (list :id "tools-code-mode:title-input" :role :user
                                                :source (list :kind :plugin :plugin "dsh-session-title-llm")
                                                :content (vector (text-block "Generate the title"))))))
          (v2-row :step/end 11 1013 (list :turn 1 :step 1))
          (v2-row :turn/end 12 1014 (list :turn 1 :reason (list :kind :completed))))))

(test v2-ptc-migration-publishes-v3-without-changing-v2-and-preserves-messages
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (id "tools-code-mode:session")
         (rows (ptc-migration-rows))
         (path (store-v2 root id rows))
         (successor (generation-log-path root nil id +session-format-version+ :none))
         (before (file-octets path)))
    (let ((read (open-read-events backend id)))
      (is (eql +session-format-version+ (getf (getf read :header) :version)))
      (is (same #(:turn/start :step/start :system/message :user/message :assistant/message :tool/call
                  :tool/ptc-dispatch-start :tool/ptc-dispatch :tool/result :agent/inbox/spliced
                  :user/message :session/title-llm-request :step/end :turn/end)
                (event-types (getf read :events)))))
    (is (equalp before (file-octets path)))
    (is (not (exists-p successor)))
    ;; A write open publishes the successor; the V2 predecessor is retained.
    (let ((writer (session-persistence-open backend id :write)))
      (session-handle-flush writer)
      (session-handle-close writer))
    (is (equalp before (file-octets path)))
    (let* ((published (scan-log (file-octets successor)))
           (events (session-log-scan-events published)))
      ;; The provider-neutral message evidence survives the PTC rename.
      (is (eq :tool/ptc-dispatch-start (getf (aref events 6) :type)))
      (is (eq :tool/ptc-dispatch (getf (aref events 7) :type)))
      (let* ((session (eikonal.harness.native.session:session-from-restore
                       id events (session-log-scan-meta published)
                       (session-log-offset (session-log-scan-inherited-event-count published))
                       :shared-frozen))
             (messages (coerce (eikonal.harness.native.session:session-derive-messages session) 'vector)))
        ;; Provider-neutral message preservation across the PTC rename.
        (is (same #("tools-code-mode:user" "tools-code-mode:assistant"
                    "tools-code-mode:result" "tools-code-mode:root-call:image-context")
                  (map 'vector (lambda (message) (getf message :id)) messages)))
        ;; The image message's plugin is rewritten by the migration.
        ;; The V4 migration lifts the released plugin wrapper into its producer
      ;; kind, so the plugin member is gone and the kind carries the identity.
      (is (eq :ptc-mode (getf (getf (aref messages 3) :source) :kind)))
        (is (eq :tool (getf (getf (aref messages 2) :source) :kind)))))
    (fixture-dispose f)))

;;; ---------------------------------------------------------------------------
;;; multi-edge-publication.spec.ts
;;; ---------------------------------------------------------------------------

(defun multi-edge-rows ()
  "The packed-chunk, system-change and reference-remap chronology."
  (let* ((config (list :provider "mock" :model "mock"))
         (message (lambda (role text)
                    (list :id text :role role :content (vector (text-block text))
                          :source (if (eq role :user) (list :kind :user)
                                      (append (list :kind :model) config)))))
         (request (lambda (seq system)
                    (v2-row :request/header seq (+ 100 seq)
                            (list :header (list :config config :system system) :reason "change")))))
    (list (v2-row :turn/start 0 100 (list :turn 1))
          (v2-row :step/start 1 101 (list :turn 1 :step 1))
          (append (v2-row :user/message 2 102 (funcall message :user "question")) (list :surface-op :append))
          (funcall request 3 "seed prompt")
          (list :type :text-chunks :seq0 4 :time0 104
                :data (list :turn 1 :step 1 :index 0 :dt (vector 1 1) :texts (vector "he" "l" "lo")))
          (v2-row :assistant/chunk 7 107 (list :turn 1 :step 1
                                               :chunk (list :type :finish :reason (list :kind :stop))))
          (append (v2-row :assistant/message 8 108
                          (list :turn 1 :step 1 :message (funcall message :assistant "hello")))
                  (list :surface-op :append :source-event-seqs (vector (vector 4 7))))
          (v2-row :step/end 9 109 (list :turn 1 :step 1))
          (v2-row :turn/end 10 110 (list :turn 1 :reason (list :kind :completed)))
          (v2-row :session/end-seed 11 111 +empty-object+)
          (v2-row :turn/start 12 112 (list :turn 2))
          (v2-row :step/start 13 113 (list :turn 2 :step 1))
          (append (v2-row :user/message 14 114 (funcall message :user "follow-up")) (list :surface-op :append))
          (funcall request 15 "changed prompt")
          (v2-row :compaction/prune 16 116 (list :shadowed-range (list :start 2 :end 8)
                                                 :shadowed-seqs (vector 2 8) :shadowed-token-count 20))
          (append (v2-row :user/message 17 117 (funcall message :user "summary"))
                  (list :surface-op (list :op :replace :start 2 :end 8) :source-event-seqs (vector 2 8)))
          (v2-row :command/run 18 118 (list :command-id "command" :name "test" :source (list :kind :user)))
          (v2-row :command/done 19 119 (list :command-id "command" :kind :success :source-event-seq 17))
          (v2-row :session/title 20 120 (list :title "title" :message-seqs (vector 2 14)
                                              :source (list :kind :fallback)))
          (funcall request 21 "changed prompt")
          (v2-row :step/end 22 122 (list :turn 2 :step 1))
          (v2-row :turn/end 23 123 (list :turn 2 :reason (list :kind :completed))))))

(test multi-edge-publication-collapses-chunks-and-remaps-references
  (dolist (version '(0 1))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id (format nil "multi-edge-v~a" version))
           (path (generation-log-path root nil id version :none))
           (before-rows (multi-edge-rows)))
      (write-octets path (json-seq (cons (list :type :session :version version :id id :created-at 1
                                               :parent-session "parent" :delegation-depth 0
                                               :seed-length 11)
                                         before-rows)))
      (let* ((before (file-octets path))
             (read (open-read-events backend id))
             (events (getf read :events)))
        (is (eql 9 (getf read :inherited)))
        (is (same #(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22)
                  (event-seqs events)))
        ;; The four packed chunk rows collapse into one assistant message.
        (let ((assistants (remove-if-not (lambda (event) (eq :assistant/message (getf event :type)))
                                         (coerce events 'list))))
          (is (= 1 (length assistants)))
          (is (eql 6 (getf (first assistants) :seq))))
        ;; The seed cut is tagged at seq 9 and the reference targets shift.
        (is (eql 9 (getf (aref events 9) :seq)))
        (is (eq :session/end-seed (getf (aref events 9) :type)))
        (is (same #(3 6) (getf (getf (aref events 15) :data) :shadowed-seqs)))
        (is (same #(3 6) (getf (aref events 16) :source-event-seqs)))
        (is (eql 16 (getf (getf (aref events 18) :data) :source-event-seq)))
        (is (same #(3 12) (getf (getf (aref events 19) :data) :message-seqs)))
        ;; A read never publishes; a write open publishes exactly one successor.
        (is (equalp before (file-octets path)))
        (let ((successor (generation-log-path root nil id +session-format-version+ :none)))
          (is (not (exists-p successor)))
          (let ((writer (session-persistence-open backend id :write)))
            (session-handle-flush writer)
            (session-handle-close writer))
          (is (equalp before (file-octets path)))
          (is (exists-p successor))
          (is (same events (session-log-scan-events (scan-log (file-octets successor)))))))
      (fixture-dispose f))))

(defun late-prompt-rows ()
  "The multi-edge rows with a final V3 prompt outside any open step."
  (append (butlast (multi-edge-rows))
          (list (v2-row :request/header 23 123
                        (list :header (list :config (list :provider "mock" :model "mock")
                                            :system "outside step")
                              :reason "change")))))

(test multi-edge-publication-refuses-a-late-prompt-outside-a-step
  (dolist (version '(0 1))
    (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
           (id (format nil "multi-edge-late-v~a" version))
           (path (generation-log-path root nil id version :none)))
      (write-octets path (json-seq (cons (list :type :session :version version :id id :created-at 1
                                               :parent-session "parent" :delegation-depth 0
                                               :seed-length 11)
                                         (late-prompt-rows))))
      (let ((before (file-octets path)))
        (dolist (access '(:read :write :read :write))
          (let ((failure (signalled-condition (lambda () (session-persistence-open backend id access)))))
            (is (typep failure 'session-format-unsupported-error))
            (is (search "outside an open step" (princ-to-string failure)))))
        (is (equalp before (file-octets path)))
        (is (not (exists-p (generation-log-path root nil id +session-format-version+ :none)))))
      (fixture-dispose f))))
