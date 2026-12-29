;;;; projection.lisp --- the timing and identity projection units
;;;;
;;;; Port of `packages/subagent/subagent/tests/timing-projection.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A session event IS a plist
;;;;     The original's `event(type, seq, time)' builds an object literal with the
;;;;     three members the fold reads.  A Common Lisp event is a plist read with
;;;;     GETF, so a case builds `(:type … :seq … :time … :data …)' directly and no
;;;;     session has to be created to control a boundary's clock.
;;;;   The registered snapshots are read out of the values object
;;;;     `values.subagentTiming' is JSON-OBJECT-FIELD over the snapshot's `:VALUES'
;;;;     object, whose two answers tell an absent unit from a member holding NIL.
;;;;   An unregistered unit answers absent, not NIL
;;;;     After the runtime's fiber is disposed, both keys leave the values object,
;;;;     which is what the original's `undefined' reports.
;;;;   The identity unit's no-value sentinel is CL:NULL
;;;;     `toBeNull()' is the symbol `COMMON-LISP:NULL', the value this port's JSON
;;;;     model spells null with.

(in-package #:eikonal.harness.native.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun probe-event (type seq time &optional data)
  "One synthetic session event carrying the three members the fold reads."
  (decode-event
   (list :type type :seq seq :time time :data (or data +empty-object+))))

(defun fold-timing (events)
  "Fold EVENTS through the timing unit and answer its client value."
  (let ((state (funcall (projection-definition-init
                         subagent-timing-projection-definition)
                        (session-header (session-create "timing-probe")) 0)))
    (dolist (event events)
      (setf state (funcall (projection-definition-apply
                            subagent-timing-projection-definition)
                           state event)))
    (funcall (projection-definition-wire-view subagent-timing-projection-definition)
             state)))

(defun timing-init ()
  "A fresh timing fold state, as a case needing the raw state reads it."
  (funcall (projection-definition-init subagent-timing-projection-definition)
           (session-header (session-create "timing-probe")) 0))

(defun timing-apply (state event)
  "Replay EVENT onto STATE through the timing unit's transition."
  (funcall (projection-definition-apply subagent-timing-projection-definition)
           state event))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test the-timing-and-identity-units-register-with-the-optional-registry
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let* ((fiber (load-plugin ctx 'subagent-runtime))
           (registry (context-get ctx +session-projections-service-name+))
           (before (session-projection-registry-snapshot
                    registry (session-create "timing-parent"))))
      (let ((values (getf before :values)))
        (is (equal (list :settled-ms 0)
                   (json-object-field values "subagentTiming")))
        ;; The identity unit registers alongside timing, and an empty log serves
        ;; its serializable null sentinel.
        (is (eq 'cl:null (json-object-field values "subagent"))))
      (fiber-dispose fiber)
      (let ((after (session-projection-registry-snapshot
                    registry (session-create "timing-parent"))))
        (let ((values (getf after :values)))
          (is (not (nth-value 1 (json-object-field values "subagentTiming"))))
          (is (not (nth-value 1 (json-object-field values "subagent")))))))))

;;; ---------------------------------------------------------------------------
;;; The timing fold
;;; ---------------------------------------------------------------------------

(test resets-inherited-seed-timing-at-the-descriptor-and-sums-later-turns
  (is (equal (list :settled-ms 5100)
             (fold-timing
              (list (probe-event :turn/start 0 100)
                    (probe-event :subagent/descriptor 1 110
                                 (list :version +subagent-descriptor-version+
                                       :mode :one-shot :provider "spawn"))
                    (probe-event :turn/end 2 300)
                    (probe-event :turn/start 3 1000)
                    (probe-event :subagent/descriptor 4 1100
                                 (list :version +subagent-descriptor-version+
                                       :mode :one-shot :provider "spawn"))
                    (probe-event :turn/end 5 4100)
                    (probe-event :turn/start 6 10000)
                    (probe-event :turn/end 7 12000))))))

(test exposes-an-open-turn-start-and-never-subtracts-time-for-reversed-boundaries
  (is (equal (list :settled-ms 0 :active (list :since 2000 :through 2500))
             (fold-timing
              (list (probe-event :turn/start 0 1000)
                    (probe-event :subagent/descriptor 1 1100
                                 (list :version +subagent-descriptor-version+
                                       :mode :one-shot :provider "spawn"))
                    (probe-event :turn/end 2 900)
                    (probe-event :turn/start 3 2000)
                    (probe-event :assistant/attempt 4 2500))))))

(test ignores-completed-pre-descriptor-turns-and-unrelated-events
  (let ((initial (timing-init)))
    (is (eq initial (timing-apply initial (probe-event :assistant/attempt 0 1))))
    (is (eq initial (timing-apply initial (probe-event :turn/end 1 2))))
    (let ((descriptor (timing-apply
                       initial
                       (probe-event :subagent/descriptor 2 3
                                    (list :version +subagent-descriptor-version+
                                          :mode :one-shot :provider "spawn")))))
      (is (eq descriptor (timing-apply descriptor (probe-event :turn/end 3 4)))))
    (is (equal (list :settled-ms 0)
               (fold-timing (list (probe-event :turn/start 0 100)
                                  (probe-event :turn/end 1 200)
                                  (probe-event :subagent/descriptor 2 300
                                               (list :version +subagent-descriptor-version+
                                                     :mode :one-shot
                                                     :provider "spawn"))))))))
