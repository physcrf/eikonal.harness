;;;; composition.lisp --- the runtime and tools installed together

(in-package #:eikonal.harness.native.tool-schedule/tests)

(in-suite tool-schedule-suite)

(defun composition-services (ctx)
  "The instances the composition takes as constructor arguments.

Read through the compat adapter's HOST-SERVICE, which is what a hosted rule
does: the fixture never asks this module to look a service up."
  (list :sessions (eikonal.harness.native.compat:host-service
                   ctx eikonal.harness.native.session:+sessions-service-name+)
        :tool-runtime (eikonal.harness.native.compat:host-service
                       ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
        :system-prompt (eikonal.harness.native.compat:host-service
                        ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)))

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

(defun install-composition (ctx store &key (start nil))
  "Register the composition over CTX's services, answering (VALUES RUNTIME STORE)."
  (let ((services (composition-services ctx)))
    (register-schedule-composition
     ctx :store store :start start
     :sessions (getf services :sessions)
     :tool-runtime (getf services :tool-runtime)
     :system-prompt (getf services :system-prompt))))

(test the-composition-registers-the-four-tools-and-the-guidance
  (let* ((ctx (composition-context))
         (store (eikonal.harness.native.schedule:make-memory-schedule-store)))
    (install-composition ctx store)
    (let* ((registry (getf (composition-services ctx) :tool-runtime))
           (names (map 'list (lambda (schema) (getf schema :name))
                       (eikonal.harness.native.tools:tool-runtime-schemas registry))))
      (dolist (name '("schedule_create" "schedule_list" "schedule_view" "schedule_edit"))
        (is (member name names :test #'equal))))
    (let* ((prompts (getf (composition-services ctx) :system-prompt))
           (text (format nil "~{~a~^~%~}"
                         (map 'list (lambda (section) (getf section :text))
                              (coerce (getf (eikonal.harness.native.system-prompt:system-prompt-assemble
                                             prompts ctx)
                                            :sections)
                                      'list)))))
      (is (search "Only create or modify scheduled tasks" text)))))

(test the-composition-delivers-a-stored-task-to-its-creator
  (let* ((ctx (composition-context))
         (store (eikonal.harness.native.schedule:make-memory-schedule-store))
         (sessions (getf (composition-services ctx) :sessions))
         (session (eikonal.harness.native.session:session-store-create sessions ctx "creator")))
    (multiple-value-bind (runtime task-store)
        (install-composition ctx store)
      (declare (ignore task-store))
      (eikonal.harness.native.schedule:schedule-store-put
       store
       (eikonal.harness.native.schedule:make-host-task
        :id "task-1" :title "Task" :prompt "deliver me"
        :timing (list :kind :rrule
                      :rrule (format nil "DTSTART:20300101T000000Z~%RRULE:FREQ=DAILY"))
        :target :this-session :creator-session-id "creator"
        :scheduled-at "2030-01-01T00:00:00.000Z" :now 0))
      (eikonal.harness.native.schedule-runtime:schedule-runtime-tick
       runtime
       (eikonal.harness.native.schedule:parse-offset-instant "2030-01-01T00:00:00.000Z"))
      (let* ((events (coerce (eikonal.harness.native.session:session-events
                              session 0 nil :decode nil)
                             'list))
             (message (find :user/message events
                            :key #'eikonal.harness.native.session:event-type)))
        (is (not (null message)))
        (let ((content (eikonal.harness.native.llm:message-content
                        (eikonal.harness.native.session:event-data message))))
          (is (equal "deliver me" (getf (aref content 0) :text))))))))
