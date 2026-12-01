;;;; index.lisp --- token-budgeted tool content with recoverable addresses
;;;;
;;;; Port of `packages/spill/spill-policy/src/index.ts'.
;;;;
;;;; One `tools/post-execute' hook prices an accepted tool result (text and the
;;;; images it carries) against `maxInlineTokens'.  An over-budget result is
;;;; written to the spill store in full and replaced by a retained head/tail plus
;;;; a notice that says where the rest went.  Missing storage, missing pricing, or
;;;; any failure keeps the inline content and logs the reason: a successful tool
;;;; call never turns into a failure because retention could not run.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `apply' is APPLY-SPILL-POLICY, and the plugin is a DEFPLUGIN
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding.  The
;;;;     plugin's name, inject list, and config schema are one DEFPLUGIN here.
;;;;   Optional services are read through the reflection store
;;;;     `ctx.get("attachments")' and friends become root-context optional reads,
;;;;     the same shape EIKONAL.HARNESS.SUBAGENT and EIKONAL.HARNESS.WEB.WEB-SEARCH-DEEPSEEK use: a
;;;;     `context-get' on the reading fiber would raise instead of answering the
;;;;     absent case.
;;;;   The decision's contexts are a vector
;;;;     `additionalContexts' is a general vector of message values, which is what
;;;;     this port's post-execute seam merges.
;;;;   Pricing is called once
;;;;     `calculator.priceImages(images)' is one call whose answer is the
;;;;     occurrence-ordered price list; the port's route pricing plist carries
;;;;     it as `:price-images', so the same single call is made and checked
;;;;     against the image count.
;;;;   `retainContent' and the notice are this package's own ports
;;;;     See retention.lisp and notice.lisp.

(in-package #:eikonal.harness.spill.spill-policy)

(defparameter +config-schema+
  (schemastery:schema-object
   (list :max-inline-tokens (schemastery:schema-number)))
  "The plugin's configuration shape: an optional result-retention budget.

Omitting it disables retention entirely — no hook is registered.")

(defun check-config (config)
  "Validate CONFIG against the row's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %root-context (ctx)
  "The root context of CTX's chain.

A slot rather than a guess: only the root object has it set, so the walk is what a
child context needs (the original's `ctx.root` is inherited, the port's is not)."
  (loop for current = ctx then (cordis:context-parent current)
        while (and current (cordis:context-parent current))
        finally (return current)))

(defun %optional-service (ctx name)
  "The service NAME CTX can reach, or NIL when none is mounted."
  (cordis:context-get (%root-context ctx) name :strict nil))

(defparameter +gap-block+
  (list :type :text :text (format nil "~c~c[...]~c~c" #\Newline #\Newline #\Newline #\Newline))
  "The separator between the retained head and tail, priced like a text block.")

(defun %pricer (ctx exec images)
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
             (llm (and provider model (%optional-service ctx 'llm)))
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

(defun %full-text (ctx content)
  "CONTENT as one text string, with an execution-readable path at each image.

Signals when an image has no readable attachment path: the spilled copy is the
recovery path, so a copy that omits an image would lie about what was saved."
  (with-output-to-string (out)
    (loop for block across content
          do (if (text-block-p block)
                 (write-string (%text-of block) out)
                 (let* ((attachments (%optional-service ctx "attachments"))
                        (fs (%optional-service ctx "fs"))
                        (attachment (getf block :attachment))
                        (access (and attachments fs
                                     (eikonal.harness.llm.llm:resolve-image-attachment-access
                                      (lambda (ref)
                                        (eikonal.harness.llm.llm:attachment-store-image-host-path
                                         attachments ref))
                                      (lambda (host-path)
                                        (eikonal.harness.llm.llm:filesystem-process-path-from-host-path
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
                      #\Newline #\Newline))
  )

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

(defun %bound (ctx exec content tool-name call-id label max-tokens)
  "CONTENT retained to MAX-TOKENS, or NIL when it already fits.

Every failure — no session owner, no spill storage, no image pricing, a storage
error — is logged and answers NIL so the caller keeps the inline content."
  (unless (every #'retainable-block-p content)
    (return-from %bound nil))
  (handler-case
      (let* ((images (coerce (remove-if-not #'image-block-p content) 'vector)))
        (let* ((price (%pricer ctx exec images))
               (total (loop for block across content sum (funcall price block))))
          (when (<= total max-tokens)
            (return-from %bound nil))
          (let* ((agent (execution-agent exec))
                 (owner (and agent
                             (session-header-id (session-header (agent-session agent))))))
            (unless owner
              (error "no session owner for ~a ~a" tool-name label))
            (let ((store (%optional-service ctx 'spill-store)))
              (unless store
                (error "no ctx.spillStore backend loaded"))
              (let* ((ref (save-text
                            store
                            (list :owner (list :session-id owner)
                                  :source (list :kind :tool
                                                :tool-name tool-name
                                                :call-id call-id
                                                :label label)
                                  :suggested-name (format nil "~a.txt" tool-name)
                                  :content (%full-text ctx content))))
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
      (cordis:logger-warn (cordis:context-logger ctx)
                          "spill-policy: ~a; keeping the inline content"
                          condition)
      nil)))

(defun apply-spill-policy (ctx config)
  "Register token retention for accepted tool results and PTC log copies.

CONFIG's `:max-inline-tokens' is the maximum estimated result tokens; its omission
disables the plugin, which is why no hook is registered at all."
  (let ((cap (getf config :max-inline-tokens)))
    (when (null cap)
      (return-from apply-spill-policy nil))
    (unless (and (integerp cap) (not (minusp cap)))
      (error "spill-policy: maxInlineTokens must be a non-negative integer (got ~a)" cap))
    (cordis:context-on
     ctx
     'tools/post-execute
     (lambda (exec result next)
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
                   (let ((retained (%bound ctx exec content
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
     :prepend t)
    nil))

(cordis:defplugin-class spill-policy () ()
  :inject (list +tool-runtime-service-name+)
  :config #'check-config)

(defmethod cordis:activate ((plugin spill-policy) scope)
  "Load the spill policy row: retain over-budget tool results behind a spill notice."
  (declare (ignore scope))
  (apply-spill-policy (cordis:lifecycle-plugin-ctx plugin)
                      (cordis:lifecycle-plugin-config plugin)))
