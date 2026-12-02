;;;; index.lisp --- token-budgeted tool content with recoverable addresses
;;;;
;;;; Port of `packages/spill/spill-policy/src/index.ts', plus the plugin tail
;;;; retold as a native service.
;;;;
;;;; One `tools/post-execute' hook prices an accepted tool result (text and the
;;;; images it carries) against `maxInlineTokens'.  An over-budget result is
;;;; written to the spill store in full and replaced by a retained head/tail plus
;;;; a notice that says where the rest went.  Missing storage, missing pricing, or
;;;; any failure keeps the inline content and logs the reason: a successful tool
;;;; call never turns into a failure because retention could not run.
;;;;
;;;; Differences from the original — and from the ported Cordis plugin:
;;;;
;;;;   `apply' is REGISTER-SPILL-POLICY, and the plugin tail is a native service
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding.  The
;;;;     plugin's `inject' list becomes +SPILL-POLICY-INJECT+, and
;;;;     SPILL-POLICY-SERVICE is the service that ACTIVATEs it.
;;;;   Every service is a constructor argument
;;;;     `ctx.spillStore', `ctx.llm', `ctx.attachments', and `ctx.fs' were
;;;;     root-context optional reads; here they travel in the constructor's
;;;;     SERVICES plist, so no body calls a context lookup.  The tool registry
;;;;     the plugin injected is kept in that plist as the composition's ordering
;;;;     dependency, exactly as the source injected it, though the hook itself
;;;;     only needs the waterfall.  The listener capability and the warning sink
;;;;     are constructor arguments too: no container event or logger accessor
;;;;     appears here.
;;;;   The listener is prepended through the supplied capability
;;;;     The source registered with `:prepend t'.  ON-PREPEND is that capability
;;;;     when the composition supplies one, and ON is the fallback, the shape
;;;;     EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC uses for its one outermost
;;;;     listener.
;;;;   The decision's contexts are a vector
;;;;     `additionalContexts' is a general vector of message values, which is what
;;;;     this port's post-execute seam merges.
;;;;   Pricing is called once
;;;;     `calculator.priceImages(images)' is one call whose answer is the
;;;;     occurrence-ordered price list; the port's route pricing plist carries it
;;;;     as `:price-images', so the same single call is made and checked against
;;;;     the image count.
;;;;   `retainContent' and the notice are this package's own ports
;;;;     See retention.lisp and notice.lisp.
;;;;
;;;; The service keeps every disposer ACTIVATE registers and DEACTIVATE runs them
;;;; in reverse.  There is exactly one today — the prepended post-execute
;;;; listener — but a partial ACTIVATE is rolled back the same way a full one is
;;;; stopped.

(in-package #:eikonal.harness.native.spill-policy)

;;; ---------------------------------------------------------------------------
;;; Conditions and restarts
;;; ---------------------------------------------------------------------------

(define-condition spill-retention-failed (condition)
  ((cause :initarg :cause :reader spill-retention-failed-cause)
   (tool-name :initarg :tool-name :reader spill-retention-failed-tool-name)
   (call-id :initarg :call-id :reader spill-retention-failed-call-id))
  (:documentation
   "Retention could not run for one accepted tool result.

It is a CONDITION rather than an ERROR: a successful tool call must not fail
because pricing or spill storage did.  SIGNAL makes the failure observable to a
handler-bind around the post-execute waterfall; without one, %BOUND logs the
failure and keeps the inline content, which is the documented fallback.  A
handler chooses between RETRY-RETENTION and USE-INLINE-CONTENT.")
  (:report (lambda (condition stream)
             (format stream "spill retention failed for ~a (~a): ~a"
                     (spill-retention-failed-tool-name condition)
                     (spill-retention-failed-call-id condition)
                     (spill-retention-failed-cause condition)))))

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schema-object
   (list :max-inline-tokens (schema-number)))
  "The service's configuration shape: an optional result-retention budget.

Omitting it disables retention entirely — no hook is registered.")

(defun check-config (config)
  "Validate CONFIG against the service's schema, for the configuration slot."
  (schema-validate +config-schema+ config))

(defun resolve-spill-policy-config (config)
  "Validate CONFIG and answer the resolved plist ACTIVATE reads.

The source's plugin ran this schema before `apply', so an omitted budget stays
omitted rather than becoming a default.  Signals when the configuration does not
fit the schema, before any listener is registered."
  (multiple-value-bind (value issues) (check-config config)
    (when issues
      (error "spill-policy: invalid configuration: ~{~a~^; ~}"
             (mapcar (lambda (issue) (format nil "~a" (first issue))) issues)))
    value))

(alexandria:define-constant +spill-policy-inject+
    (list +tool-runtime-service-name+)
  :test #'equalp
  :documentation "The service the original plugin injected, in its own order.

The native service takes the registry in its SERVICES plist as a constructor
argument, so the composition starts it first; this constant is the row's
`:inject' spelling.")

;;; ---------------------------------------------------------------------------
;;; The retained framing
;;; ---------------------------------------------------------------------------

(defparameter +gap-block+
  (list :type :text :text (format nil "~c~c[...]~c~c" #\Newline #\Newline #\Newline #\Newline))
  "The separator between the retained head and tail, priced like a text block.")

(defun %pricer (services exec images)
  "A function pricing one retainable block for EXEC's route.

IMAGES are the result's image blocks; their cost comes from the route's image
pricing and includes the descriptor text.  Text costs the fixed estimate.  Signals
when the route has no image pricing or the calculator answers a different
occurrence count."
  (let ((costs (make-hash-table :test #'eq)))
    (when (plusp (length images))
      (let* ((agent (execution-agent exec))
             (header (and agent (session-request-header (agent-session agent))))
             (routed (getf header :config))
             (provider (or (getf routed :provider) (getf (getf agent :options) :provider)))
             (model (or (getf routed :model) (getf (getf agent :options) :model)))
             (llm (and provider model (getf services :llm)))
             (pricing (and llm (llm-image-request-pricing llm provider model))))
        (unless pricing
          (error "the current model has no image token calculator"))
        (let ((prices (funcall (getf pricing :price-images) images)))
          (unless (= (length prices) (length images))
            (error "image token calculator returned an inconsistent occurrence count"))
          (loop for index from 0 below (length images)
                for image = (aref images index)
                for price = (aref prices index)
                do (setf (gethash image costs)
                         (+ (getf price :visual-tokens)
                            (estimate-content (vector (list :type :text
                                                            :text (getf price :text))))))))))
    (lambda (block)
      (if (image-block-p block)
          (gethash block costs)
          (estimate-content (vector block))))))

(defun %full-text (services content)
  "CONTENT as one text string, with an execution-readable path at each image.

Signals when an image has no readable attachment path: the spilled copy is the
recovery path, so a copy that omits an image would lie about what was saved."
  (with-output-to-string (out)
    (loop for block across content
          do (if (text-block-p block)
                 (write-string (%text-of block) out)
                 (let* ((attachments (getf services :attachments))
                        (fs (getf services :fs))
                        (attachment (getf block :attachment))
                        (access (and attachments fs
                                     (resolve-image-attachment-access
                                      (lambda (ref)
                                        (attachment-store-image-host-path
                                         attachments ref))
                                      (lambda (host-path)
                                        (filesystem-process-path-from-host-path
                                         fs host-path))
                                      attachment))))
                   (unless access
                     (error "image ~a has no readable attachment path"
                            (getf attachment :attachment-id)))
                   (format out "~c[Image: ~s; ~a; ~ax~a. Use read_image to view it.]~c"
                           #\Newline
                           (getf access :readonly-path)
                           (getf attachment :media-type)
                           (getf attachment :width)
                           (getf attachment :height)
                           #\Newline))))))

(defun %notice-block (ref omitted-bytes)
  "The text block carrying the spill notice for REF."
  (list :type :text
        :text (format nil "~c~c~a~c~c"
                      #\Newline #\Newline
                      (format-spill-notice (list :kind :exact :count omitted-bytes)
                                           ref)
                      #\Newline #\Newline)))

(defun %merge-adjacent-text (blocks)
  "BLOCKS with adjacent text blocks joined, which is one framing cost on the wire."
  (let ((out '()))
    (dolist (block (coerce blocks 'list))
      (let ((previous (car out)))
        (if (and previous (text-block-p block) (text-block-p previous))
            (setf (car out)
                  (list :type :text
                        :text (concatenate 'string (%text-of previous) (%text-of block))))
            (push (if (text-block-p block)
                      (list :type :text :text (%text-of block))
                      block)
                  out))))
    (coerce (nreverse out) 'vector)))

(defun %bound (services exec content tool-name call-id label max-tokens)
  "CONTENT retained to MAX-TOKENS, or NIL when it already fits.

Every failure signals SPILL-RETENTION-FAILED and is logged; RETRY-RETENTION
re-runs retention, and USE-INLINE-CONTENT (the default) keeps the caller's
inline content.  A successful tool call never becomes a failure because
retention could not run."
  (unless (every #'retainable-block-p content)
    (return-from %bound nil))
  (restart-case
      (handler-case
          (let* ((images (coerce (remove-if-not #'image-block-p content) 'vector)))
            (let* ((price (%pricer services exec images))
                   (total (loop for block across content sum (funcall price block))))
              (when (<= total max-tokens)
                (return-from %bound nil))
              (let* ((agent (execution-agent exec))
                     (owner (and agent
                                 (session-header-id (session-header (agent-session agent))))))
                (unless owner
                  (error "no session owner for ~a ~a" tool-name label))
                (let ((store (getf services :spill-store)))
                  (unless store
                    (error "no spill store backend loaded"))
                  (let* ((ref (save-text
                               store
                               (list :owner (list :session-id owner)
                                     :source (list :kind :tool
                                                   :tool-name tool-name
                                                   :call-id call-id
                                                   :label label)
                                     :suggested-name (format nil "~a.txt" tool-name)
                                     :content (%full-text services content))))
                         (total-bytes (loop for block across content
                                            when (text-block-p block)
                                              sum (%utf8-bytes (%text-of block))))
                         (worst-notice (%notice-block ref total-bytes))
                         (reserved (+ (funcall price +gap-block+)
                                      (funcall price worst-notice))))
                    (when (> (funcall price worst-notice) max-tokens)
                      (error "spill notice for ~a exceeds maxInlineTokens" tool-name))
                    (let* ((retained (retain-content content
                                                     (max 0 (- max-tokens reserved))
                                                     price))
                           (head (retained-content-head retained))
                           (tail (retained-content-tail retained))
                           (footer (%notice-block ref
                                                  (retained-content-omitted-bytes retained))))
                      (if (and (zerop (length head)) (zerop (length tail)))
                          (vector footer)
                          (%merge-adjacent-text
                           (concatenate 'vector head (vector +gap-block+) tail
                                        (vector (list :type :text
                                                      :text (getf footer :text))))))))))))
        (error (condition)
          (signal 'spill-retention-failed
                  :cause condition :tool-name tool-name :call-id call-id)
          (funcall (getf services :warn)
                   "spill-policy: ~a; keeping the inline content"
                   condition)
          nil))
    (retry-retention ()
      :report "Retry retaining this tool result."
      (%bound services exec content tool-name call-id label max-tokens))
    (use-inline-content ()
      :report "Keep the inline result; retention is abandoned."
      nil)))

;;; ---------------------------------------------------------------------------
;;; The post-execute hook
;;; ---------------------------------------------------------------------------

(defun %post-execute (services cap exec result next)
  "Retain EXEC's accepted RESULT through NEXT when the budget is exceeded."
  (let ((decision (funcall next)))
    (if (or (not (eq (getf decision :kind) :accept))
            ;; `Object.hasOwn(decision, "value")': a stated value wins over
            ;; content, so retention must not touch it.
            (and (member :value decision) t)
            ;; The read tool owns its own result offloading.
            (equal (execution-name exec) "read"))
        decision
        (let* ((content (or (getf decision :content) (getf result :content)))
               (parent (execution-parent exec))
               (has-images (some #'image-block-p content)))
          (if (and parent (not has-images))
              ;; A text-only PTC binding keeps its own log-only spill path.
              decision
              (let ((retained (%bound services exec content
                                      (execution-name exec) (execution-call-id exec)
                                      (if parent "dispatch" "result")
                                      cap)))
                (if (null retained)
                    decision
                    (let ((contexts
                            (coerce (or (getf decision :additional-contexts) #())
                                    'list)))
                      (when (and parent
                                 (not (getf result :is-error))
                                 has-images
                                 (not (some #'image-block-p retained)))
                        (push (create-user-message retained (list :kind :ptc-mode))
                              contexts))
                      (list* :kind :accept
                             :content retained
                             (when contexts
                               (list :additional-contexts
                                     (coerce (nreverse contexts) 'vector))))))))))))

(defun register-spill-policy (services config)
  "Register token retention for accepted tool results and PTC log copies.

SERVICES is the composition's plist: the injected `:tools' registry, the optional
`:spill-store', `:llm', `:attachments', and `:fs' instances, the `:on' and
`:on-prepend' listener capabilities, and the `:warn' sink.  CONFIG's
`:max-inline-tokens' is the maximum estimated result tokens; its omission
disables the service, which is why no listener is registered at all.

Answers the disposers, in registration order, that withdraw what this call
started."
  (unless (getf services :tools)
    (error "spill-policy: the tool registry was not supplied"))
  (unless (getf services :warn)
    (error "spill-policy: the warning sink was not supplied"))
  (let ((cap (getf config :max-inline-tokens)))
    (when (null cap)
      (return-from register-spill-policy '()))
    (unless (and (integerp cap) (not (minusp cap)))
      (error "spill-policy: maxInlineTokens must be a non-negative integer (got ~a)" cap))
    (let ((register (or (getf services :on-prepend) (getf services :on))))
      (unless register
        (error "spill-policy: the listener capability was not supplied"))
      (list
       (funcall register
                'tools/post-execute
                (lambda (exec result next)
                  (%post-execute services cap exec result next)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service spill-policy-service
    (:documentation
     "Token-budgeted tool results with a recoverable spill address.

SERVICES is the plist of the injected tool registry and the optional spill store,
llm runtime, attachment store, and filesystem, plus the listener capabilities and
the warning sink the composition supplies; the service resolves no service through
a context.  CONFIGURATION is the row's own config, whose `:max-inline-tokens'
decides whether anything is registered at all.

ACTIVATE resolves the configuration first, then registers the one prepended
`tools/post-execute' listener and keeps its disposer; DEACTIVATE runs every
disposer in reverse.")
  ((services :initarg :services :reader spill-policy-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader spill-policy-service-configuration)
   (disposers :initform '() :accessor spill-policy-service-disposers)))

(defmethod activate ((service spill-policy-service))
  "Resolve the budget, then register the post-execute retention listener.

A configuration that does not fit the schema or names an unusable budget refuses
before the listener lands, so a refused row leaves the waterfall untouched."
  (let ((config (resolve-spill-policy-config
                 (spill-policy-service-configuration service))))
    (setf (spill-policy-service-disposers service)
          (register-spill-policy (spill-policy-service-services service) config)))
  service)

(defmethod deactivate ((service spill-policy-service))
  "Withdraw the listener, and anything a future registration adds, in reverse.

Safe after a partial ACTIVATE: the disposer list is only what landed."
  (dolist (dispose (reverse (spill-policy-service-disposers service)))
    (funcall dispose))
  (setf (spill-policy-service-disposers service) '())
  (values))
