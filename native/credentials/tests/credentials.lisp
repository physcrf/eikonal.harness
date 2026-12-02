;;;; credentials.lisp --- the grammars and the seam over the memory provider

(in-package #:eikonal.harness.native.credentials/tests)

(in-suite credentials-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a vector of entries would
never match what the provider produced.  Conses and strings it already compares
pairwise."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        (t (equal a b))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

;;; ---------------------------------------------------------------------------
;;; The reference grammar
;;; ---------------------------------------------------------------------------

(test the-ref-constructor-brands-posix-shell-identifiers
  "A reference is an environment-variable name, and the constructor returns it."
  (dolist (valid '("DEEPSEEK_API_KEY" "_private" "lower_case9"))
    (is (string= valid (credential-ref valid)))))

(test the-ref-constructor-rejects-every-other-shape
  "Every shape a reference cannot have is refused as a TYPE-ERROR."
  (dolist (invalid '("" "9LEADING" "WITH-DASH" "WITH SPACE" "ns:key"))
    (let ((condition (handler-case (progn (credential-ref invalid) nil)
                       (error (caught) caught))))
      (is (typep condition 'type-error))
      (is (search "must match" (princ-to-string condition))))))

(test the-ref-name-predicate-answers-what-the-constructor-accepts
  "A consumer asks before resolving, so a name outside the grammar is not an error."
  (dolist (valid '("DEEPSEEK_API_KEY" "_private" "lower_case9"))
    (is (credential-ref-name-p valid)))
  (dolist (invalid '("" "9LEADING" "WITH-DASH" "WITH SPACE" "ns:key"))
    (is (not (credential-ref-name-p invalid)))))

;;; ---------------------------------------------------------------------------
;;; The record-key grammar
;;; ---------------------------------------------------------------------------

(test the-segment-predicate-answers-whether-a-key-would-accept-it
  "The shapes an arbitrary settings dictionary key can take that a record id cannot."
  (dolist (valid '("llm-pi-ai" "openai-codex" "a" "z9"))
    (is (credential-key-segment-p valid)))
  (dolist (invalid '("" "My_Proxy" "z.ai" "UPPER" "9leading" "a/b"))
    (is (not (credential-key-segment-p invalid)))))

(test a-key-joins-two-valid-segments-and-reads-them-back
  "The two halves are the scope and the id, and the `/` separates them."
  (let ((key (credential-key "llm-pi-ai" "openai")))
    (is (string= "llm-pi-ai/openai" key))
    (is (string= "llm-pi-ai" (credential-key-scope key)))
    (is (string= "openai" (credential-key-id key)))
    (is (string= key (parse-credential-key key)))))

(test a-key-refuses-a-segment-outside-the-grammar
  "Neither half may be anything but a lowercase hyphenated identifier."
  (is (typep (handler-case (progn (credential-key "My_Proxy" "openai") nil)
               (error (caught) caught))
             'type-error))
  (is (typep (handler-case (progn (credential-key "llm" "9leading") nil)
               (error (caught) caught))
             'type-error)))

(test a-stored-key-must-be-exactly-two-segments
  "A joined form that is not `<scope>/<id>` is refused rather than rebuilt."
  (dolist (invalid '("llm" "llm/" "/openai" "a/b/c" "My_Proxy/openai" ""))
    (let ((condition (handler-case (progn (parse-credential-key invalid) nil)
                       (error (caught) caught))))
      (is (typep condition 'type-error))
      (is (search "must be" (princ-to-string condition))))))

;;; ---------------------------------------------------------------------------
;;; The seam through the memory provider
;;; ---------------------------------------------------------------------------

(test the-service-mounts-under-the-name-a-consumer-resolves
  "The adapter provides the provider under the seam's key, not its class name."
  (let* ((ctx (booted '("DEEPSEEK_API_KEY" "sk-seeded")))
         (ref (credential-ref "DEEPSEEK_API_KEY")))
    (is (typep (host-service ctx +credentials-service-name+) 'credentials))
    (is (same (list :value "sk-seeded" :source "memory")
              (credential-resolve (host-service ctx +credentials-service-name+) ref)))
    (is (same (list :configured t :source "memory" :writable t)
              (credential-describe (host-service ctx +credentials-service-name+) ref)))))

(test an-empty-stored-value-is-absent-everywhere
  "A blank never masquerades as a configured secret."
  (let* ((ctx (booted '("DEEPSEEK_API_KEY" "")))
         (provider (host-service ctx +credentials-service-name+))
         (ref (credential-ref "DEEPSEEK_API_KEY")))
    (is (null (credential-resolve provider ref)))
    (is (same (list :configured nil :writable t)
              (credential-describe provider ref)))))

(test set-and-unset-commit-and-emit-the-change
  "The committed change reaches a listener, once per write that changed something."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (ref (credential-ref "DEEPSEEK_API_KEY"))
         (events '()))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (subject) (push subject events)))
    (credential-set provider ref "sk-live")
    (is (same (list :value "sk-live" :source "memory")
              (credential-resolve provider ref)))
    (credential-unset provider ref)
    (is (null (credential-resolve provider ref)))
    (is (same (list ref ref) (nreverse events)))))

(test an-empty-set-is-refused-and-an-absent-unset-is-silent
  "The two refusals the seam's own contract states."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (ref (credential-ref "DEEPSEEK_API_KEY"))
         (events '()))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (subject) (push subject events)))
    (is (search "empty value"
                (error-text (lambda () (credential-set provider ref "")))))
    (credential-unset provider ref)
    (is (null events))))

(test the-service-leaves-with-its-fiber
  "Disposing the provider's fiber unregisters the name."
  (multiple-value-bind (ctx fiber) (boot)
    (is (typep (host-service ctx +credentials-service-name+) 'credentials))
    (cordis:fiber-dispose fiber)
    (is (null (cordis:context-get ctx +credentials-service-name+)))))

(test a-throwing-listener-cannot-starve-the-ones-behind-it
  "Containment is the reviewed listener-lifecycle contract, and it is reported."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (ref (credential-ref "DEEPSEEK_API_KEY"))
         (seen 0))
    (capture-logger-warnings ctx)
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (subject)
                         (declare (ignore subject))
                         (error "first listener boom")))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (subject)
                         (declare (ignore subject))
                         (incf seen)))
    (credential-notify-updated provider ref)
    (is (= 1 seen))
    (is (warned-about-p "reference-updated listener"))
    (is (warned-about-p "first listener boom"))))

;;; ---------------------------------------------------------------------------
;;; The record half
;;; ---------------------------------------------------------------------------

(defun grant (payload)
  "A grant record holding PAYLOAD verbatim."
  (list :kind :grant :payload payload))

(test a-record-round-trips-through-every-read-and-write
  "Presence, discriminant, enumeration, read-decide-write, and removal."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (key (credential-key "llm-pi-ai" "openai"))
         (events '()))
    (cordis:context-on ctx 'credentials/record-updated
                       (lambda (subject) (push subject events)))

    ;; Nothing stored yet, and a description still answers the writability.
    (is (null (credential-read-record provider key)))
    (is (same (list :configured nil :writable t)
              (credential-describe-record provider key)))
    (is (same #() (credential-list-records provider)))

    ;; A modify that writes, then one that declines.
    (is (same (grant '(:access "a1"))
              (credential-modify-record
               provider key (lambda (current)
                              (declare (ignore current))
                              (grant '(:access "a1"))))))
    (is (same (list :configured t :kind :grant :writable t)
              (credential-describe-record provider key)))
    (is (same (grant '(:access "a1"))
              (credential-modify-record
               provider key (lambda (current)
                              (is (same (grant '(:access "a1")) current))
                              nil))))
    (is (same (vector (list :key key :kind :grant))
              (credential-list-records provider)))
    (is (same (grant '(:access "a1")) (credential-read-record provider key)))
    (is (same (list key) (nreverse events)))

    ;; A removal commits, and a second one is a no-op.
    (credential-delete-record provider key)
    (credential-delete-record provider key)
    (is (null (credential-read-record provider key)))
    (is (same (list key key) (nreverse events)))))

(test an-api-key-record-keeps-its-provider-environment-verbatim
  "The env map is string-keyed, so a name's case survives the seam."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (key (credential-key "llm-deepseek" "aws"))
         (record (list :kind :api-key :env '("AWS_PROFILE" "dev"))))
    (credential-modify-record provider key (lambda (current)
                                             (declare (ignore current))
                                             record))
    (is (same record (credential-read-record provider key)))
    (is (string= "dev" (second (member "AWS_PROFILE"
                                       (api-key-record-env (credential-read-record provider key))
                                       :test #'string=))))))

(test a-record-write-can-carry-a-record-with-neither-key-nor-env
  "Presence alone is what configured means for a record."
  (let* ((ctx (booted))
         (provider (host-service ctx +credentials-service-name+))
         (key (credential-key "llm-pi-ai" "codex")))
    (credential-modify-record provider key (lambda (current)
                                             (declare (ignore current))
                                             (list :kind :api-key)))
    (is (same (list :configured t :kind :api-key :writable t)
              (credential-describe-record provider key)))))
