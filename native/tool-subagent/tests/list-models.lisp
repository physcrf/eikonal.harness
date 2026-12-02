;;;; list-models.lisp --- the child-route discovery tool's cases
;;;;
;;;; Port of `list-models.spec.ts'.  The subject is a model-facing adapter over the
;;;; LLM service's own catalog, so a case pins the text the model reads and the
;;;; refusals that let it correct its own request.  The catalog and the exact-model
;;;; metadata are canned through the three discovery operations, which is the
;;;; boundary the tool reaches for.

(in-package #:eikonal.harness.native.tool-subagent/tests)

(in-suite tool-suite)

(defun list-models-definition (fixture &optional (policy (test-policy '("p" "a"))))
  "The discovery tool registered for FIXTURE under POLICY."
  (let ((ctx (tool-fixture-ctx fixture)))
    (register-list-subagent-models
     ctx
     (cordis:context-get ctx +tool-runtime-service-name+)
     (cordis:context-get ctx 'eikonal.harness.native.llm:llm)
     policy))
  (registered-tool fixture +list-subagent-models-name+))

(defun discovery (definition arguments)
  "The text one discovery call on DEFINITION answers."
  (funcall (json-object-field definition "execute") arguments
           (list :agent nil :signal nil)))

(defun providers-catalog (&rest entries)
  "A canned provider catalog from ENTRIES, each `(id name)'."
  (map 'vector (lambda (entry)
                 (list :id (first entry) :name (second entry)))
       entries))

(defun models-catalog (&rest entries)
  "A canned model catalog from ENTRIES, each `(id name [:description])'."
  (map 'vector (lambda (entry)
                 (list :provider "p" :id (first entry) :name (second entry)
                       :description (third entry)))
       entries))

(defun model-info (&key (id "a") (name "A") description reasoning)
  "One canned exact-model result."
  (list :id id :name name :description description :reasoning reasoning))

(test the-discovery-offers-only-the-providers-the-session-may-use
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider") '("q" "Other"))
                      :models (models-catalog)
                      :model-info (model-info))
      ;; One allowed provider, one line; a second route for the same provider does
      ;; not offer it twice, and a provider the routes never name is not offered at
      ;; all.
      (is (string= "p — Provider"
                   (discovery (list-models-definition
                               fixture (test-policy '("p" "a") '("p" "b")))
                              +empty-object+)))))
  ;; A catalog with nothing the Session may use says so rather than answering
  ;; nothing.
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider"))
                      :models (models-catalog)
                      :model-info (model-info))
      (is (string= "(no LLM providers)"
                   (discovery (list-models-definition fixture (test-policy '("q" "x")))
                              +empty-object+))))))

(test the-discovery-refuses-a-request-it-cannot-honour
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider"))
                      :models (models-catalog)
                      :model-info (model-info))
      (let ((definition (list-models-definition fixture (test-policy '("p" "a")))))
        ;; A model without its provider cannot be resolved.
        (signals error (discovery definition (list "model" "a")))
        ;; An empty value is stated and refused rather than read as an omission.
        (signals error (discovery definition (list "provider" "")))
        (signals error (discovery definition (list "provider" "p" "model" "")))
        ;; A provider the Session may not use is refused before any catalog read...
        (signals error (discovery definition (list "provider" "q")))
        ;; ...and an allowed provider that is not registered is refused with the ids
        ;; the model could use instead.
        (let ((message (handler-case (progn (discovery definition (list "provider" "r")) nil)
                         (error (condition) (princ-to-string condition)))))
          (is (search "not registered; available providers: p" message)))
        ;; A model outside the captured routes is refused too.
        (signals error (discovery definition (list "provider" "p" "model" "z")))))))

(test the-discovery-lists-the-advertised-models-the-session-may-choose
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider"))
                      :models (models-catalog '("a" "A" "first") '("b" "B") '("c" "C"))
                      :model-info (model-info))
      (let ((definition (list-models-definition fixture (test-policy '("p" "a") '("p" "b")))))
        ;; Only the captured routes are offered, and a description follows a colon.
        (is (string= (format nil "p/a — A: first~%p/b — B")
                     (discovery definition (list "provider" "p")))))))
  ;; A provider whose every advertised model is filtered out says so.
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider"))
                      :models (models-catalog '("a" "A"))
                      :model-info (model-info))
      (is (string= "(no advertised models for p)"
                   (discovery (list-models-definition fixture (test-policy '("p" "z")))
                              (list "provider" "p")))))))

(test the-discovery-inspects-one-exact-model-and-its-efforts
  (with-tool-fixture (fixture)
    (with-llm-catalog
        (:providers (providers-catalog '("p" "Provider"))
         :models (models-catalog '("a" "A"))
         :model-info (model-info
                      :id "a" :name "A" :description "fast"
                      :reasoning (list :efforts (vector (list :id "low" :name "Low")
                                                        (list :id "high" :name "High"
                                                              :description "slow")
                                                        (list :id "max" :name "Max"))
                                       :default-effort "high")))
      (is (string= (concatenate
                    'string
                    "p/a — A: fast" (string #\Newline)
                    "Reasoning efforts:" (string #\Newline)
                    "low — Low" (string #\Newline)
                    "high (default) — High: slow" (string #\Newline)
                    "max — Max")
                   (discovery (list-models-definition fixture (test-policy '("p" "a")))
                              (list "provider" "p" "model" "a"))))))
  ;; A model that advertises no efforts says so rather than rendering nothing, and
  ;; a model outside the captured routes is never inspected.
  (with-tool-fixture (fixture)
    (with-llm-catalog (:providers (providers-catalog '("p" "Provider"))
                      :models (models-catalog '("a" "A"))
                      :model-info (model-info :id "a" :name "A"))
      (let ((definition (list-models-definition fixture (test-policy '("p" "a")))))
        (is (string= (concatenate 'string
                                  "p/a — A" (string #\Newline)
                                  "Reasoning efforts:" (string #\Newline)
                                  "(no advertised reasoning efforts)")
                     (discovery definition (list "provider" "p" "model" "a"))))
        (signals error (discovery definition (list "provider" "p" "model" "z")))))))
