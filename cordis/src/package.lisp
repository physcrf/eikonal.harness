;;;; package.lisp --- package definition
;;;;
;;;; Types that both sides of the context/fiber cycle read (PROP, IMPL,
;;;; PLUGIN-SPEC) live in utils.lisp, the first compiled file.  Holding the
;;;; shared data types there is what lets every source file compile in
;;;; dependency order without forward declarations of any function.

(defpackage #:cordis
  (:use #:cl)
  ;; `plugin-spec` has a slot the original calls `provide`, and a defstruct slot
  ;; name lives in the variable namespace, so CL:PROVIDE has to step aside.
  (:shadow #:provide)
  (:export
   ;; conditions
   #:plugin-activation-failed
   #:plugin-activation-failed-plugin
   #:plugin-activation-failed-cause
   #:cordis-error #:cordis-error-code
   #:inactive-effect-error #:invalid-effect-error #:invalid-plugin-error
   #:invalid-inject-error #:invalid-inject-error-inject
   #:validation-error #:aggregate-error #:aggregate-error-errors
   #:property-error #:property-error-name
   #:cannot-get-error #:cannot-get-error-reason
   #:cannot-set-error #:cannot-set-error-reason
   #:duplicate-property-error #:duplicate-property-error-kind
   #:duplicate-service-error #:duplicate-service-error-provider

   ;; context
   #:make-context #:context #:context-p
   #:context-root #:context-parent #:context-fiber
   #:context-events #:context-registry #:context-logger-service
   #:context-filter #:context-receiver
   #:context-isolate-table #:context-intercept-table
   #:context-auto-isolate-p
   #:context-extend #:context-isolate #:context-intercept #:context-reparent
   #:context-isolate-label #:*built-in-properties*
   #:context-get #:context-set #:context-provide
   #:context-accessor #:context-mixin #:context-effect

   ;; events
   #:updating-fiber
   #:events-dispatch
   #:context-on #:context-once
   #:context-emit #:context-parallel #:context-serial
   #:context-bail #:context-waterfall
   #:bailed-p

   ;; plugins
   #:context-plugin #:context-inject
   #:defplugin #:defservice
   #:register-plugin #:lookup-plugin #:make-plugin-spec
   #:plugin-spec-p #:plugin-spec-name #:plugin-spec-inject
   #:plugin-spec-provide #:plugin-spec-intercept #:plugin-spec-callback
   #:plugin-spec-invoke
   #:plugin-runtime-name #:plugin-runtime-fibers #:plugin-runtime-callback
   #:plugin-runtime-config #:plugin-runtime-invoke
   #:object-plugin #:plugin-apply
   #:plugin #:lifecycle-plugin-ctx #:lifecycle-plugin-config
   #:plugin-scope #:plugin-scope-ctx #:plugin-scope-disposers
   #:plugin-scope-add-disposer #:plugin-scope-dispose #:with-plugin-scope
   #:activate #:deactivate #:defplugin-class #:activate-plugin-class
   #:skip-plugin
   #:registry-service #:registry-next-uid #:registry-size #:registry-resolve
   #:find-plugin-by-name
   #:registry-get #:registry-has #:registry-delete
   #:registry-plugin #:registry-inject
   #:registry-keys #:registry-values #:registry-entries #:registry-foreach
   #:inject-resolve #:resolve-config

   ;; fiber
   #:fiber #:fiber-uid #:fiber-state #:fiber-name #:fiber-ctx #:fiber-parent
   #:fiber-inject #:fiber-config #:fiber-raw-config #:fiber-store #:fiber-error
   #:fiber-epoch #:fiber-inertia #:fiber-hooks #:fiber-disposables #:fiber-runtime
   #:fiber-await #:fiber-restart #:fiber-update #:fiber-dispose
   #:fiber-effect #:fiber-get-effects #:fiber-assert-active
   #:effect-meta #:make-effect-meta #:effect-meta-label #:effect-meta-children

   ;; service
   #:service #:service-ctx #:service-name #:service-config
   #:service-resolve-config #:service-merge-config #:service-available-p
   #:service-filter #:service-extend #:service-member

   ;; reflect
   #:context-reflect #:reflect-props #:reflect-store
   #:reflect-get #:reflect-get-impl #:reflect-set #:reflect-provide
   #:reflect-accessor #:reflect-mixin #:reflect-notify
   #:impl-fiber #:impl-name #:impl-value

   ;; logger
   #:logger-service #:logger #:message #:exporter
   #:make-exporter #:make-message #:exporter-colors #:exporter-max-length
   #:exporter-levels #:exporter-formatters #:exporter-export-fn
   #:context-logger #:context-log-error
   #:logger-name #:logger-level #:logger-meta
   #:logger-error #:logger-info #:logger-warn #:logger-debug
   #:logger-service-add-exporter #:logger-service-buffer
   #:logger-service-buffer-size #:logger-service-sn-message
   #:logger-service-exporters #:logger-exporter-threshold
   #:message-sn #:message-ts #:message-name #:message-type #:message-level
   #:message-args #:message-fiber
   #:format-log #:logger-color #:logger-code
   #:+log-error+ #:+log-info+ #:+log-warn+ #:+log-debug+
   #:*c16* #:*c256* #:*default-formatters*

   ;; utils
   #:disposable-list #:make-disposable-list
   #:dl-push #:dl-delete #:dl-clear #:dl-length #:dl-values
   #:hash-has-key-p #:split-lines #:hyphenate))

(in-package #:cordis)

(declaim (type hash-table *plugins* *effect-meta* *default-formatters*))
(declaim (type vector *c16* *c256*))
(declaim (type list *built-in-properties*))
