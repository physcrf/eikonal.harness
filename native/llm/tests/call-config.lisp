;;;; call-config.lisp --- call-header equality and request identity

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +base-config+ (list :provider "p" :model "m"))

(test compares-every-field-including-the-stop-list
  (is (call-config-equals +base-config+ +base-config+))
  (is (not (call-config-equals +base-config+ (list :provider "x" :model "m"))))
  (is (not (call-config-equals +base-config+ (list :provider "p" :model "x"))))
  (is (not (call-config-equals (list* :reasoning-effort "high" +base-config+) +base-config+)))
  (is (call-config-equals (list* :reasoning-effort "high" +base-config+)
                          (list* :reasoning-effort "high" +base-config+)))
  (is (not (call-config-equals (list* :temperature 0.5 +base-config+) +base-config+)))
  (is (not (call-config-equals (list* :max-tokens 1 +base-config+)
                               (list* :max-tokens 2 +base-config+))))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+) +base-config+)))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+)
                               (list* :stop (vector "a" "b") +base-config+))))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+)
                               (list* :stop (vector "b") +base-config+))))
  (is (call-config-equals (list* :stop (vector "a" "b") +base-config+)
                          (list* :stop (vector "a" "b") +base-config+))))

(test marks-only-the-exact-request-object
  ;; A copy with the same content is not one, which is the distinction the marker
  ;; exists to make: the loop's request is a pure function of the session log.
  (let* ((request (list :provider "mock" :model "model" :messages (vector)))
         (copy (copy-list request)))
    (is (not (is-agent-loop-request request)))
    (is (eq request (mark-agent-loop-request request)))
    (is (is-agent-loop-request request))
    (is (not (is-agent-loop-request copy)))
    (is (not (is-agent-loop-request (list :provider "mock" :model "model"
                                          :messages (vector)))))))

;;; ---------------------------------------------------------------------------
;;; Per-call configuration
;;;

(test merging-controls-lets-later-fields-replace-earlier-ones
  (let ((merged (merge-call-controls (list :reasoning-effort "low" :temperature 0.5)
                                     (list :reasoning-effort "high" :max-tokens 100))))
    ;; Later fields replace earlier ones; an added field joins the plist wherever
    ;; SETF GETF puts it, so the comparison is per field.
    (is (equal "high" (getf merged :reasoning-effort)))
    (is (equal 0.5 (getf merged :temperature)))
    (is (equal 100 (getf merged :max-tokens))))
  ;; An absent member keeps the base value.
  (is (equal '(:temperature 0.2)
             (merge-call-controls (list :temperature 0.2) '()))))

(test a-configuration-hook-cannot-change-the-route
  ;; The hook sees the proposed controls and the model metadata.
  (let ((seen nil))
    (is (equal '(:temperature 0.1)
               (apply-call-configuration
                (list :temperature 0.7) (list :id "m1")
                (lambda (controls model)
                  (setf seen (list controls model))
                  (list :temperature 0.1)))))
    (is (equal (list (list :temperature 0.7) (list :id "m1")) seen)))
  ;; Naming a provider or model is refused: that is request-header state.
  (let ((caught nil))
    (handler-case (apply-call-configuration
                   '() '() (lambda (controls model)
                             (declare (ignore controls model))
                             (list :provider "other")))
      (error () (setf caught t)))
    (is (not (null caught))))
  ;; An unknown control is refused too.
  (let ((caught nil))
    (handler-case (apply-call-configuration
                   '() '() (lambda (controls model)
                             (declare (ignore controls model))
                             (list :top-k 5)))
      (error () (setf caught t)))
    (is (not (null caught))))
  ;; Without a hook the controls stand as proposed.
  (is (equal '(:temperature 0.7) (apply-call-configuration '(:temperature 0.7) '() nil))))

(test the-resolved-configuration-precedence
  (let ((header (list :provider "p" :model "m" :reasoning-effort "low")))
    ;; The caller's proposal wins over the header.
    (is (equal "high"
               (getf (resolve-call-config header (list :reasoning-effort "high")
                                          (list :reasoning-effort t :max-tokens t))
                     :reasoning-effort)))
    ;; An adapter default applies only where neither stated one.
    (let ((resolved (resolve-call-config header '() (list :reasoning-effort t :max-tokens t))))
      (is (equal "low" (getf resolved :reasoning-effort)))
      (is (eq t (getf resolved :max-tokens))))
    ;; The route always comes through.
    (let ((resolved (resolve-call-config header '() nil)))
      (is (equal "p" (getf resolved :provider)))
      (is (equal "m" (getf resolved :model))))))

;;; ---------------------------------------------------------------------------
;;; Request-only user input
;;;

(test a-request-only-input-has-no-identity-or-source
  (let ((input (make-request-user-input (vector (list :type :text :text "context")))))
    (is (eq :user (getf input :role)))
    (is (null (getf input :id)))
    (is (request-user-input-p input))
    (is (eq input (validate-request-message input))))
  ;; A durable message keeps its identity and is accepted too.
  (let ((message (create-user-message (vector (list :type :text :text "hi"))
                                      (list :kind :user))))
    (is (not (request-user-input-p message)))
    (is (eq message (validate-request-message message))))
  ;; A user input that names a source is neither shape.
  (let ((caught nil))
    (handler-case (validate-request-message (list :role :user :id nil
                                                  :content (vector)
                                                  :source (list :kind :user)))
      (error () (setf caught t)))
    (is (not (null caught))))
  ;; A message with no identity at all is the request-only shape, so it is accepted;
  ;; an assistant message without one is not.
  (is (request-user-input-p (validate-request-message (list :role :user :content (vector)))))
  (let ((caught nil))
    (handler-case (validate-request-message (list :role :assistant :content (vector)))
      (error () (setf caught t)))
    (is (not (null caught)))))
