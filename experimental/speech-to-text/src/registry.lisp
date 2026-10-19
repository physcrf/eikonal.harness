;;;; registry.lisp --- providers, selection, and the snapshot
;;;;
;;;; Port of the provider-facing half of
;;;; `packages/experimental/speech-to-text/src/index.ts': the roster, explicit
;;;; routing of one request, and the complete readiness snapshot.
;;;;
;;;; Differences from the original:
;;;;   The roster and selection are plists
;;;;     The service holds Maps and volatile settings; a selection here is a plist of
;;;;     `:PROVIDERS' (registration order), `:DEFAULT-PROVIDER', and `:LANGUAGE', so
;;;;     the routing rules are pure functions a test can drive.
;;;;   Asynchronous preparation is not ported
;;;;     `prepare'/'cancelPreparation' and the follow() stream need the provider's
;;;;     live preparation task; the snapshot's preparation state is carried as data.
;;;;                                                                                
;;;; The routing rules are the original's: an omitted id or language falls back to
;;;; the composition's selection, an unavailable provider is refused by name, and an
;;;; unsupported language is refused with both identities — never silently routed to
;;;; another provider.

(in-package #:eikonal.harness.experimental.speech-to-text)

(defstruct (speech-provider (:constructor make-speech-provider
                                (&key id name (location "host-local") (languages '())
                                      (preparation (list :phase "ready")))))
  "One registered recognizer's public facts."
  (id "" :read-only t)
  (name "" :read-only t)
  (location "host-local" :read-only t)
  (languages '() :read-only t)
  (preparation (list :phase "ready") :read-only t))

(defstruct (speech-selection (:constructor make-speech-selection
                                (&key (providers '()) (default-provider "") (language "auto"))))
  "The composition's live selection."
  (providers '() :read-only t)
  (default-provider "" :read-only t)
  (language "auto" :read-only t))

(defun %provider-by-id (selection id)
  (find id (speech-selection-providers selection) :key #'speech-provider-id :test #'equal))

(defun speech-selected-provider (selection id language)
  "The provider ID must name with LANGUAGE must support, or the original's refusal."
  (let ((provider (%provider-by-id selection id)))
    (unless provider
      (error "Speech provider is unavailable: ~a" id))
    (unless (member language (speech-provider-languages provider) :test #'equal)
      (error "Speech provider ~a does not support language: ~a" id language))
    provider))

(defun speech-resolve (selection request)
  "Apply composition defaults and capture the selected provider.

REQUEST is a plist of optional `:PROVIDER-ID', `:LANGUAGE', and `:AUDIO'.  Answers a
plist of `:PROVIDER', `:AUDIO', and `:LANGUAGE' — the resolved input `transcribe'
executes, with no fallback path to another provider."
  (let* ((id (or (getf request :provider-id) (speech-selection-default-provider selection)))
         (language (or (getf request :language) (speech-selection-language selection))))
    (list :provider (speech-selected-provider selection id language)
          :audio (getf request :audio)
          :language language)))

(defun speech-snapshot (selection)
  "Read provider readiness and the current selection together, as one detached observation."
  (list :providers
        (coerce (loop for provider in (speech-selection-providers selection)
                      collect (list :id (speech-provider-id provider)
                                    :name (speech-provider-name provider)
                                    :location (speech-provider-location provider)
                                    :languages (speech-provider-languages provider)
                                    :preparation (speech-provider-preparation provider)))
                'vector)
        :selection (list :provider-id (speech-selection-default-provider selection)
                         :language (speech-selection-language selection))))
