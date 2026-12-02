;;;; composition.lisp --- the runtime and tools installed together

(in-package #:eikonal.harness.schedule.tool-schedule/tests)

(in-suite tool-schedule-suite)

(defun composition-context ()
  "A context with the session store, the tool registry, and the prompt registry."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    ;; The execution form is a composition decision; the fixture mounts the
    ;; native executor a shipped composition loads.
    (eikonal.harness.test-support.agent-loop-testkit:mount-native-executor ctx)
    ctx))

(test the-composition-registers-the-four-tools-and-the-guidance
  (let* ((ctx (composition-context))
         (store (eikonal.harness.schedule.schedule:make-memory-schedule-store)))
    (register-schedule-composition ctx :store store :start nil)
    (let* ((registry (cordis:context-get ctx
                                         eikonal.harness.native.tools:+tool-runtime-service-name+))
           (names (map 'list (lambda (schema) (getf schema :name))
                       (eikonal.harness.native.tools:tool-runtime-schemas registry))))
      (dolist (name '("schedule_create" "schedule_list" "schedule_view" "schedule_edit"))
        (is (member name names :test #'equal))))
    (let* ((prompts (cordis:context-get ctx
                                        eikonal.harness.native.system-prompt:+system-prompt-service-name+))
           (text (format nil "~{~a~^~%~}"
                         (map 'list (lambda (section) (getf section :text))
                              (coerce (getf (eikonal.harness.native.system-prompt:system-prompt-assemble
                                             prompts ctx)
                                            :sections)
                                      'list)))))
      (is (search "Only create or modify scheduled tasks" text)))))

(test the-composition-delivers-a-stored-task-to-its-creator
  (let* ((ctx (composition-context))
         (store (eikonal.harness.schedule.schedule:make-memory-schedule-store))
         (sessions (cordis:context-get ctx
                                       eikonal.harness.native.session:+sessions-service-name+))
         (session (eikonal.harness.native.session:session-store-create sessions ctx "creator")))
    (multiple-value-bind (runtime task-store)
        (register-schedule-composition ctx :store store :start nil)
      (declare (ignore task-store))
      (eikonal.harness.schedule.schedule:schedule-store-put
       store
       (eikonal.harness.schedule.schedule:make-host-task
        :id "task-1" :title "Task" :prompt "deliver me"
        :timing (list :kind :rrule
                      :rrule (format nil "DTSTART:20300101T000000Z~%RRULE:FREQ=DAILY"))
        :target :this-session :creator-session-id "creator"
        :scheduled-at "2030-01-01T00:00:00.000Z" :now 0))
      (eikonal.harness.schedule.schedule-runtime:schedule-runtime-tick
       runtime
       (eikonal.harness.schedule.schedule:parse-offset-instant "2030-01-01T00:00:00.000Z"))
      (let* ((events (coerce (eikonal.harness.native.session:session-events session 0 nil :decode nil) 'list))
             (message (find :user/message events
                            :key #'eikonal.harness.native.session:event-type)))
        (is (not (null message)))
        (let ((content (eikonal.harness.native.llm:message-content
                        (eikonal.harness.native.session:event-data message))))
          (is (equal "deliver me" (getf (aref content 0) :text))))))))
