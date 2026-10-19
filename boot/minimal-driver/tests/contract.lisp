;;;; contract.lisp --- the in-process turn API a co-resident host uses

(in-package #:eikonal.harness.boot.minimal-driver/tests)

(in-suite minimal-driver-suite)

;;; The editor next door drives a turn by calling these two functions in the same
;;; image.  They were reachable only through `::', which made every rename a
;;; silent breaking change for that host.  These checks pin the export.

(test the-in-process-turn-api-is-exported
  (dolist (name '("RUN-TURN" "TURN-TRANSCRIPT"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.boot.minimal-driver)
      (is (not (null symbol)))
      (is (eq status :external)))
    ;; An exported name is only a contract if it also names a function.
    (is (fboundp (find-symbol name '#:eikonal.harness.boot.minimal-driver)))))

;;; ---------------------------------------------------------------------------
;;; The main agent's preset
;;; ---------------------------------------------------------------------------

(defparameter +config+ (list :provider "deepseek" :model "deepseek-chat"))

(test an-absent-preset-leaves-the-deployment-route-alone
  ;; NIL must reproduce exactly what the driver passed before presets existed.
  (let ((normalized (eikonal.harness.boot.minimal-driver:normalize-agent-preset nil +config+)))
    (is (null (getf normalized :id)))
    (is (null (getf normalized :meta)))
    (is (equal (list :provider "deepseek" :model "deepseek-chat")
               (getf normalized :options)))))

(test a-preset-overrides-the-route-and-records-its-id
  (let ((normalized (eikonal.harness.boot.minimal-driver:normalize-agent-preset
                     (list :id "standard" :model "deepseek-reasoner" :max-tokens 4096)
                     +config+)))
    (is (equal "standard" (getf normalized :id)))
    ;; The id travels to the session header, which is how a reader learns the preset later.
    (is (equal "standard" (getf (getf normalized :meta) :agent-preset)))
    (is (equal "deepseek-reasoner" (getf (getf normalized :options) :model)))
    ;; The provider the preset did not state keeps coming from the deployment.
    (is (equal "deepseek" (getf (getf normalized :options) :provider)))
    (is (= 4096 (getf (getf normalized :options) :max-tokens)))))

(test a-preset-must-state-an-id
  (is (search "must state a non-empty :id string"
              (eikonal.harness.util.test-support:refusal-of
               (lambda () (eikonal.harness.boot.minimal-driver:normalize-agent-preset
                           (list :model "m") +config+)))))
  (is (search "must state a non-empty :id string"
              (eikonal.harness.util.test-support:refusal-of
               (lambda () (eikonal.harness.boot.minimal-driver:normalize-agent-preset
                           (list :id 42) +config+))))))

(test an-unknown-preset-key-is-refused-by-name
  ;; A typo must fail here, not by silently leaving the model on the wrong route.
  (let ((message (eikonal.harness.util.test-support:refusal-of
                  (lambda () (eikonal.harness.boot.minimal-driver:normalize-agent-preset
                              (list :id "standard" :temprature 0.2) +config+)))))
    ;; The report prints symbols the way the reader does, so the comparison is case-insensitive.
    (let ((folded (string-upcase message)))
      (is (search ":TEMPRATURE IS NOT ONE OF" folded))
      (is (search ":REASONING-EFFORT" folded)))))
