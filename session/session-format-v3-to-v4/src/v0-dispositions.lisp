;;;; dispositions.lisp --- the frozen released-v0 event inventory
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/dispositions.ts.
;;;;
;;;; One entry per released-v0 event type, naming exactly which payload members
;;;; must be present, which additional ones are admitted, and which nested
;;;; members are owner-opaque — retained as lossless JSON with no nested
;;;; Session-sequence interpretation.  The table is the whole vocabulary of the
;;;; first released generation: an event type absent from it is one this format
;;;; never wrote, which is why the validators treat absence as "unknown".
;;;;
;;;; Differences from the original:
;;;;
;;;;   The table is an alist and a lookup function
;;;;     `RELEASED_V0_EVENT_DISPOSITIONS' is a JavaScript Record indexed by a
;;;;     string key.  Two callers do different things with it: the validators
;;;;     index it by the event's own type, and the v1-to-v2 dispositions filter
;;;;     its entries into a second table.  A plist indexed by name would lose
;;;;     the order the filter walks, so here it is an ALIST, with
;;;;     RELEASED-V0-EVENT-DISPOSITION as the indexed read.  The order is the
;;;;     original's insertion order, which is what the second generation's
;;;;     filter relies on being able to reproduce.
;;;;   Keys are event-type keywords, not strings
;;;;     An event type is a keyword throughout EIKONAL.HARNESS.CORE.SESSION, and
;;;;     EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE records that the persistent vocabulary
;;;;     is matched with EQ.  So the table's keys are the keywords themselves.
;;;;   The sorted inventory sorts by code unit, not by collation
;;;;     Upstream sorts with `localeCompare(right, "en")'.  ICU collation
;;;;     compares letters ahead of punctuation, so it can order
;;;;     `agent-preset/selected' after `agent/inbox/spliced' where a code-unit
;;;;     comparison does the opposite.  No caller depends on the difference —
;;;;     the one place the exported order is asserted re-sorts both sides — so
;;;;     this port uses the plain STRING< order and does not carry a collation
;;;;     table for one inventory list.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

(defun define-released-payload-disposition (&optional required optional opaque)
  "Build one exact released payload-member disposition.

REQUIRED members must be present, OPTIONAL ones are admitted as well, and OPAQUE
members are retained as lossless JSON without nested semantic inspection.  The
answer is a plist, and the three lists are copied so a caller that keeps the
lists it passed cannot change a declaration already made."
  (list :required (copy-list required)
        :optional (copy-list optional)
        :opaque (copy-list opaque)))

(defparameter +released-v0-event-dispositions+ (list
   (cons :agent-preset/selected
         (define-released-payload-disposition '(:agent-preset)))
   (cons :agent/inbox/spliced
         (define-released-payload-disposition '(:target :start :inserted)
                                              '(:removed-count :outcome)))
   (cons :approval/asked
         (define-released-payload-disposition '(:id :tool-name) '(:call-id :reason)))
   (cons :approval/decided
         (define-released-payload-disposition '(:id :outcome)))
   (cons :approval/policy
         (define-released-payload-disposition '(:policy) '(:source)))
   (cons :assistant/chunk
         (define-released-payload-disposition '(:turn :step :chunk)))
   (cons :assistant/message
         (define-released-payload-disposition '(:turn :step :message) '(:usage :interrupted)))
   (cons :command/done
         (define-released-payload-disposition '(:command-id :kind) '(:text :source-event-seq)))
   (cons :command/run
         (define-released-payload-disposition '(:command-id :name :source) '(:args)))
   (cons :compaction/end
         (define-released-payload-disposition '(:compaction-id :turn) '(:source-command-id :error)))
   (cons :compaction/prune
         (define-released-payload-disposition '(:shadowed-range :shadowed-seqs
                                                :shadowed-token-count)))
   (cons :compaction/start
         (define-released-payload-disposition '(:compaction-id :turn) '(:source-command-id)))
   (cons :compaction/summary
         (define-released-payload-disposition '(:compaction-id :summary :shadowed-range
                                                :shadowed-seqs :shadowed-token-count
                                                :provider :model)
                                              '(:source-command-id :max-tokens :usage
                                                :raw-output :llm-stream-call)))
   (cons :feedback/record
         (define-released-payload-disposition '(:text)))
   (cons :goal/change
         (define-released-payload-disposition '(:kind :version :operation)
                                              '(:goal :rounds-started :created-at :updated-at
                                                :cleared :cleared-at)))
   (cons :hook/invoked
         (define-released-payload-disposition '(:turn :point :dialect :handler-id) '(:matcher)))
   (cons :hook/result
         (define-released-payload-disposition '(:turn :point :handler-id :decision :duration-ms)
                                              '(:exit-code :stderr-summary)))
   (cons :llm/retry
         (define-released-payload-disposition '(:retry-id :turn :step :provider :mode :policy-key
                                                :retry :delay-ms :failure)
                                              '(:max-retries)))
   (cons :llm/retry-started
         (define-released-payload-disposition '(:retry-id :turn :step :retry)))
   (cons :model/selection
         (define-released-payload-disposition '(:provider :model) '(:reasoning-effort)))
   (cons :permission/preset
         (define-released-payload-disposition '(:preset)))
   (cons :plan/mode
         (define-released-payload-disposition '(:active)))
   (cons :request/context
         (define-released-payload-disposition '(:provider :model) '(:context-window)))
   (cons :request/header
         (define-released-payload-disposition '(:header :reason) '(:starts-series)))
   (cons :sandbox/mode
         (define-released-payload-disposition '(:mode) '(:source)))
   (cons :schedule/change
         (define-released-payload-disposition '(:version :operation)
                                              '(:schedule :id :accepted-at)))
   (cons :session-log-deepseek/delivery-accepted
         (define-released-payload-disposition '(:session-id :through-seq)))
   (cons :session/end-seed
         (define-released-payload-disposition))
   (cons :session/title
         (define-released-payload-disposition '(:title :message-seqs :source)))
   (cons :session/title-llm-request
         (define-released-payload-disposition '(:title-provider :message-seqs :route :system
                                                :messages :max-tokens)))
   (cons :step/end
         (define-released-payload-disposition '(:turn :step)))
   (cons :step/start
         (define-released-payload-disposition '(:turn :step)))
   (cons :subagent/descriptor
         (define-released-payload-disposition '(:mode :version :provider)
                                              '(:label :agent-provider :agent-model
                                                :agent-reasoning-effort :persona :tool-filter)))
   (cons :subagent/model-selection-policy
         (define-released-payload-disposition '(:allowed-models)))
   (cons :team/member
         (define-released-payload-disposition '(:version :team-id :member)))
   (cons :team/message/delivered
         (define-released-payload-disposition '(:version :team-id :message-id :target-id)))
   (cons :team/message/queued
         (define-released-payload-disposition '(:version :team-id :message)))
   (cons :team/task
         (define-released-payload-disposition '(:version :team-id :task)))
   (cons :todo/write
         (define-released-payload-disposition '(:todos)))
   (cons :tool-workflow/agent-end
         (define-released-payload-disposition '(:run-id :seq :outcome)))
   (cons :tool-workflow/agent-start
         (define-released-payload-disposition '(:run-id :seq :label :child-id) '(:phase)))
   (cons :tool-workflow/run-end
         (define-released-payload-disposition '(:run-id :stop-reason)))
   (cons :tool-workflow/run-start
         (define-released-payload-disposition '(:run-id :name)))
   (cons :tool/call
         (define-released-payload-disposition '(:turn :step :call-id :name :arguments)))
   (cons :tool/code-dispatch
         (define-released-payload-disposition '(:root-call-id :parent-call-id :sub-call-id :name
                                                :arguments :is-error :content)
                                              nil
                                              '(:arguments)))
   (cons :tool/code-dispatch-start
         (define-released-payload-disposition '(:root-call-id :parent-call-id :sub-call-id :name
                                                :arguments)
                                              nil
                                              '(:arguments)))
   (cons :tool/result
         (define-released-payload-disposition '(:turn :step :message) '(:error :meta) '(:meta)))
   (cons :turn/end
         (define-released-payload-disposition '(:turn :reason)))
   (cons :turn/start
         (define-released-payload-disposition '(:turn)))
   (cons :user/message
         (define-released-payload-disposition '(:role :id :content :source)))
   (cons :web/deepseek-search-llm-request
         (define-released-payload-disposition '(:endpoint :api-version :body))))
  "The frozen released-v0 event and payload-member inventory.

A parameter rather than a constant: the table is built by calling
DEFINE-RELEASED-PAYLOAD-DISPOSITION at load time, which a DEFCONSTANT initializer
would have to call at compile time, before the function exists.

Every listed member is preserved by the identity edge.  A member named in a
disposition's OPAQUE list stays lossless JSON with no nested Session-sequence
interpretation.  Nested merge-extensible discriminants validate known variants
and preserve unknown variants as owner-opaque JSON.")

(defun released-v0-event-disposition (type)
  "The disposition of event TYPE, or NIL when the released format never wrote it.

NIL is the answer the validators read as \"unknown type\", and it is the same
answer an absent Record member gives upstream."
  (cdr (assoc type +released-v0-event-dispositions+ :test #'eq)))

(defparameter +released-v0-event-types+
  (coerce (sort (mapcar #'car +released-v0-event-dispositions+) #'string< :key #'symbol-name)
          'vector)
  "Stable sorted released-v0 event inventory, as a vector of type keywords.

See the file header for why this sorts by code unit rather than by collation.")
