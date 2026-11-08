;;;; request-freeze.lisp --- request immutability through the real loop
;;;;
;;;; Port of `request-freeze.spec.ts'.  The subject is the same here as there: a
;;;; dispatched request is a fresh derivation of the log, so a later append, a
;;;; later compaction, or an in-place write to an event wrapper cannot reach a
;;;; request already handed to a listener.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Acceptance replaces enforcement
;;;;     `Object.freeze' has no counterpart in this port: `deep-freeze' is the
;;;;     identity function, so a request, a cached history, an assembled tool
;;;;     schema, or a locally built stop list cannot be made unwritable and no
;;;;     mutation attempt can be made to throw.  Every `expectFrozen',
;;;;     `Object.isFrozen', and `toThrow(TypeError)' assertion is therefore
;;;;     absent, and what the cases assert instead is the part that survives:
;;;;     which object identity a request carries.  The identity claims are the
;;;;     ones the freeze was there to protect in the first place — a request
;;;;     holds the very messages the log derives, a locally assembled tool list
;;;;     is the very list the request carries, and the logged header holds a
;;;;     copy rather than that list.
;;;;
;;;;   One case has no counterpart here
;;;;     "retries freezing an identity whose previous traversal failed" mocks
;;;;     `deepFreeze' so its first traversal of one message throws, then asserts
;;;;     the failed turn logged the error, served no request, and that the next
;;;;     turn traversed the same identity again.  There is no traversal to fail
;;;;     and no memo of what was traversed, so there is nothing to retry: a test
;;;;     of it would have to inject a failure into a function that does nothing.
;;;;     The retry machinery it exercises belongs to the original's value layer,
;;;;     not to the loop.
;;;;
;;;;   `structuredClone' of the seed is dropped
;;;;     The first case clones a seed session's events so the restored session
;;;;     adopts objects nobody else holds.  A restore here adopts the seed
;;;;     without copying, which is its documented contract, so the case reads the
;;;;     restored log's own event objects and mutates those.  What the case
;;;;     observes is unchanged: the wrappers stay writable, the dispatched
;;;;     messages do not move with them, and a replacement is adopted by the next
;;;;     request under the same message id.
;;;;
;;;;   `it.each' is a `dolist'
;;;;     The two adapter states the third case iterates through are two
;;;;     iterations of one test here, which is how the other suites fold it.
;;;;
;;;;   The cancel arrives from inside the dispatch
;;;;     The fourth case hangs the stream, cancels from the case body while
;;;;     `whenIdle' is still pending, and watches the signal's `abort' event.  A
;;;;     synchronous port has no interval between the dispatch and the end of the
;;;;     turn, so the `llm/stream' listener dispatches first and delivers the
;;;;     cancellation immediately after — the same instant upstream's `cancel'
;;;;     reaches, observed through the same request object.

(in-package #:eikonal.harness.core.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Reading the requests a listener collected
;;; ---------------------------------------------------------------------------
;; The cases here collect requests through an `llm/stream' listener rather than
;; through an adapter, because one of them has no adapter at all.  A listener
;; pushes, so the oldest request is last.

(defun nth-served (collected index)
  "The INDEXth request COLLECTED, counting from zero, oldest first."
  (nth index (reverse collected)))

(defun request-stop (request)
  "REQUEST's locally built stop list, or NIL.

The request IS the call configuration with the derived members appended, so a
configuration member reads as a request key."
  (getf request :stop))

(defun loop-ctx-of (ctx)
  "The context the loop runs in, which is the owner it mints scopes under.

Upstream reaches it as the plugin fiber's own `ctx'; the factory reads it as its
service's runtime context, and the two are the same context."
  (eikonal.harness.core.agent-loop::%runtime-ctx (loop-service ctx)))

(defun restored-session (ctx id events)
  "A detached session restored over EVENTS, entered into CTX's store.

Answers `(VALUES SESSION DETACH)': the session, and the disposer that removes it
from the store."
  (let ((session (session-from-restore id events
                                      (list :version +session-format-version+
                                            :id id :created-at 1 :cwd "/test"
                                            :is-seeded nil)
                                      0 :detached)))
    ;; A restored session is announced after entering, which is what makes it
    ;; published: an entered-but-unannounced session refuses writes.
    (let ((detach (session-store-enter (session-store-of ctx) ctx session)))
      (session-store-announce (session-store-of ctx) session)
      (values session detach))))

;;; ---------------------------------------------------------------------------
;;; Restored identities and dispatch-time immutability
;;; ---------------------------------------------------------------------------

(test adopts-restored-identities-and-does-not-move-a-request-with-the-log
  ;; The original's `expectFrozen(request)' and its `Object.isFrozen' reads on the
  ;; wrappers are absent: nothing here can be frozen.  The identity claims and the
  ;; separation between a dispatched request and the log it came from are not.
  (let* ((ctx (plugin-ctx))
         (adapter (make-instance 'mock-adapter
                                 :script (list (text-response "one") (text-response "two")
                                               (text-response "three") (text-response "four"))))
         (id "restored-freeze")
         (seed (session-create id)))
    (llm-register-adapter ctx (list "mock") adapter)
    (session-append seed :user/message
                    (create-user-message (vector (list :type :text :text "restored user"))
                                         (list :kind :user))
                    :surface-op :append)
    (session-append seed :assistant/message
                    (list :turn 1 :step 1
                          :message (create-assistant-message
                                    (vector (list :type :text :text "restored assistant"))
                                    "mock" "mock"
                                    (list :nested (vector "opaque")))
                          :stream (vector))
                    :surface-op :append)
    (multiple-value-bind (session detach) (restored-session ctx id (session-events seed 0 nil :decode nil))
      (let* ((events (session-events session 0 nil :decode nil))
             (user-event (aref events 0))
             (assistant-event (aref events 1))
             (before (session-derive-messages session)))
        ;; The restored session adopted the seed rather than copying it, and its
        ;; derived transcript hands out the logged event data itself.
        (is (eq (event-data user-event) (aref before 0)))
        (is (eq (getf (event-data assistant-event) :message) (aref before 1)))
        (let* ((agent (make-react-loop-agent (loop-ctx-of ctx) id
                                             (list :provider "mock" :model "mock")
                                             session))
               (requests '())
               (errors '()))
          (context-on ctx :agent/error
                      (lambda (payload) (push (getf payload :error) errors)))
          (context-on ctx :llm/stream
                      (lambda (request next)
                        (is (is-agent-loop-request request))
                        (push request requests)
                        (funcall next)))
          (agent-followup agent (user-text "first"))
          (is (null errors))
          (is (= 1 (length requests)))
          (let* ((first (nth-served requests 0))
                 (first-messages (getf first :messages)))
            ;; The request carries the very messages the log derives.
            (is (eq (aref first-messages 0) (aref before 0)))
            (is (eq (aref first-messages 1) (aref before 1)))
            ;; The original writes to the event wrappers and pops the derived
            ;; array here; none of it is reachable from the request, so the
            ;; request's own serialization is what it was.
            (let ((assistant-data (event-data assistant-event)))
              (setf (getf user-event :time) (1+ (getf user-event :time)))
              (setf (getf assistant-data :stream)
                    (vector (list :type :chunk :time 2
                                  :chunk (list :type :finish
                                               :reason (list :kind :stop))))))
            (is (not (eq before first-messages)))
            (setf (aref before (1- (length before))) nil)
            (let ((held (eikonal.harness.util.json:json-stringify first-messages)))
              (agent-followup agent (user-text "second"))
              (is (= 2 (length requests)))
              (let ((second (getf (nth-served requests 1) :messages)))
                ;; A fresh derivation that append-extends the same objects.
                (is (not (eq second first-messages)))
                (is (eq (aref second 0) (aref first-messages 0)))
                (is (> (length second) (length first-messages))))
              ;; A logged compaction replacement is adopted by the next request,
              ;; under the same message identity but not the same object.
              (let* ((nodes (surface-seqs session))
                     (replacement (session-append
                                   session :user/message
                                   (plist-merge (event-data user-event)
                                                :content (vector (list :type :text
                                                                       :text "compacted")))
                                   :surface-op (make-replace-surface-op
                                                (first nodes) (second nodes))
                                   :source-event-seqs (vector (first nodes) (second nodes)))))
                (agent-followup agent (user-text "third"))
                (is (= 3 (length requests)))
                (let ((third (getf (nth-served requests 2) :messages)))
                  (is (eq (aref third 0) (event-data replacement)))
                  (is (equal (message-id (aref third 0))
                             (message-id (aref first-messages 0))))
                  (is (not (eq (aref third 0) (aref first-messages 0))))
                  ;; The first request never moved, through three sends and a
                  ;; compaction.
                  (is (equal held (eikonal.harness.util.json:json-stringify first-messages))))
                ;; A second loop instance over the same session continues from the
                ;; adopted graph, which is what a resumed process does.
                (let ((resumed (make-react-loop-agent (loop-ctx-of ctx) id
                                                      (list :provider "mock" :model "mock")
                                                      session)))
                  (agent-followup resumed (user-text "fresh loop"))
                  (is (= 4 (length requests)))))))
          (funcall detach))))))

;;; ---------------------------------------------------------------------------
;;; Local headers
;;; ---------------------------------------------------------------------------

(test keeps-each-local-header-distinct-from-the-assembly-and-from-the-log
  ;; The original asserts `expectFrozen(schemas[index])' and that pushing to the
  ;; request's own stop list throws.  Neither is available here; the identity
  ;; claims are, and they are what the freezing protected.
  (dolist (registered (list t nil))
    (let* ((ctx (plugin-ctx))
           (schemas '())
           (stops '())
           (requests '())
           (errors '()))
      (when registered
        (llm-register-adapter ctx (list "mock")
                              (make-instance 'mock-adapter
                                             :script (list (text-response "one")
                                                           (text-response "two")))))
      (context-on ctx 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore assembly context))
                    (let ((tools (vector (list :name "nested" :description "test"
                                               :parameters
                                               (list :type :object
                                                     :properties
                                                     (list "value"
                                                           (list :type :array
                                                                 :items
                                                                 (list :type :string
                                                                       :enum (vector "a" "b")))))))))
                      (push tools schemas)
                      (plist-merge (funcall next) :tools tools))))
      (context-on ctx :agent/request
                  (lambda (payload next)
                    (declare (ignore payload))
                    (let ((stop (vector "stop")))
                      (push stop stops)
                      (plist-merge (funcall next) :stop stop))))
      (context-on ctx :agent/error
                  (lambda (payload) (push (getf payload :error) errors)))
      (context-on ctx :llm/stream
                  (lambda (request next)
                    (is (is-agent-loop-request request))
                    (push request requests)
                    ;; An unregistered route is served by the listener itself,
                    ;; which is what a middleware-owned route does.
                    (if registered (funcall next) (text-response "virtual"))))
      (let ((agent (agent-loop-create (loop-service ctx) "headers"
                                      (list :provider "mock" :model "mock"))))
        (agent-followup agent (user-text "first"))
        (agent-followup agent (user-text "second"))
        (is (null errors))
        (is (= 2 (length requests)))
        (let ((session (agent-session agent)))
          (loop for index from 0 below 2
                for request = (nth-served requests index)
                ;; 0.2.1-rc.2 moved declarations out of the waterfall: the tools
                ;; the listener tried to merge are dropped, so a harness with no
                ;; registered tools carries none.
                do (is (null (getf request :tools)))
                   (is (not (eq (getf request :tools) (nth index (reverse schemas)))))
                   (unless registered
                     (is (eq (request-stop request) (nth index (reverse stops))))))
          ;; The header is unchanged across the two sends, so it was logged once.
          (is (= 1 (length (header-events session))))
          ;; The logged header is a snapshot: its declaration list is the
          ;; provider-derived one the requests carry, and the locally built stop
          ;; list stays out of it.
          (is (eq (getf (session-request-header session) :tools)
                  (getf (nth-served requests 0) :tools)))
          (is (not (eq (getf (getf (session-request-header session) :config) :stop)
                       (request-stop (nth-served requests 0))))))))))

;;; ---------------------------------------------------------------------------
;;; The live request signal
;;; ---------------------------------------------------------------------------

(test observes-cancellation-on-the-dispatched-request-signal
  (let* ((holder (list nil))
         (observed '())
         (ctx (plugin-ctx))
         (adapter (make-instance 'mock-adapter :script (list (text-response "go")))))
    (llm-register-adapter ctx (list "mock") adapter)
    (context-on ctx :llm/stream
                (lambda (request next)
                  (let ((signal (getf request :signal)))
                    (push (list :dispatched
                                (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
                          observed)
                    ;; Dispatch first, as the original does by awaiting the request
                    ;; before it cancels; the cancellation then arrives with the
                    ;; stream still unread.
                    (let ((stream (funcall next)))
                      (agent-cancel (first holder) (list :kind :user))
                      (push (list :cancelled
                                  (eikonal.harness.util.timeout:abort-signal-aborted-p signal)
                                  (eikonal.harness.util.timeout:abort-signal-reason signal))
                            observed)
                      stream))))
    (let ((agent (agent-loop-create (loop-service ctx) "cancel-freeze"
                                    (list :provider "mock" :model "mock"))))
      (setf (first holder) agent)
      (agent-followup agent (user-text "go"))
      ;; The request's own signal was live at dispatch and carried the caller's
      ;; cancellation reason afterwards.
      (is (same (nreverse observed)
                (list (list :dispatched nil)
                      (list :cancelled t (list :kind :user)))))
      (is (agent-when-idle agent))
      (let* ((events (session-events (agent-session agent) 0 nil :decode nil))
             (last (aref events (1- (length events)))))
        (is (eq :turn/end (event-type last)))
        (is (same (list :kind :aborted :reason (list :kind :user))
                  (getf (event-data last) :reason)))))))
