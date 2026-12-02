;;;; suite.lisp --- the suite, its mount fixture, and its entry point
;;;;
;;;; Differences from the source suite:
;;;;
;;;;   The module is mounted as a native service
;;;;     The source loaded the Cordis plugin `timer', which mixed six helpers
;;;;     onto the root context.  Here MOUNT-TIMER constructs TIMER-SERVICE and
;;;;     mounts it through `native-context-plugin'; the adapter maps the service's
;;;;     own `:timer-service' key onto +TIMER-SERVICE-NAME+ (the `timer' symbol a
;;;;     consumer imports), so HOST-SERVICE resolves the same instance production
;;;;     code receives.
;;;;
;;;;   The instance replaces the mixed-in context members
;;;;     The helpers are ordinary functions over the service, so every case
;;;;     passes the instance as their first argument instead of reading a member
;;;;     back with `context-get'.  Disposing the adapter's fiber ends the service's
;;;;     lifetime and cancels every timer it owns, which is the behavioral
;;;;     replacement for the source's per-caller fiber effect.
;;;;
;;;;   Plugin-metadata assertions are gone
;;;;     The source's `context-get' of `timer', `timeout', `interval', `throttle',
;;;;     and `debounce' read the mixin.  The mount case below keeps the part that
;;;;     is behavior — the instance is provided under the consumer key and each
;;;;     helper is callable through it — and drops the plugin-shape checks.

(in-package #:eikonal.harness.native.timer/tests)

(def-suite timer-suite
  :description "The native disposable timer helpers and the service that owns them.")

(in-suite timer-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

;; The hosted rule a composition row's construction goes through.  The service
;; takes only the registration context, so the rule names no service key; a rule
;; that did would have to quote the key symbol, because the adapter passes a
;; context and the rule is the only place that knows the consumer's name.
(eikonal.harness.native.compat:define-hosted-service
    eikonal.harness.native.timer:timer-service (host config)
  :context host)

(defun mount-timer (ctx)
  "Mount the native timer service over CTX, as the tree's row does.

Answers (VALUES SERVICE FIBER): the instance HOST-SERVICE resolves under
+TIMER-SERVICE-NAME+ and the adapter fiber whose disposal stops the service."
  (let ((fiber (context-plugin
                ctx 'native-context-plugin
                (list :services (list :timer-service)
                      :provide (list (cons :timer-service +timer-service-name+))))))
    (values (host-service ctx +timer-service-name+) fiber)))

(defun unmount (fiber)
  "Dispose FIBER, running the mounted service's DEACTIVATE."
  (fiber-dispose fiber))

(eikonal.harness.util.test-support:define-test-runner
    run-tests timer-suite "Native timer Common Lisp port")
