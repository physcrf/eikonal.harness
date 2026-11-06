;;;; index.lisp --- native execution, selected by the composition
;;;;
;;;; Port of `@deepseek-ai/dsh-tool-executor-native/src/index.ts'.  The plugin is
;;;; one statement: this deployment runs native function calling.  Mounting it
;;;; replaces whatever executor the composition inherited, and unmounting it
;;;; restores the registry's built-in default — which is why it returns the
;;;; disposer TOOL-RUNTIME-SET-EXECUTOR answers instead of swallowing it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The executor class lives in EIKONAL.HARNESS.CORE.TOOLS
;;;;     Upstream's package owns `NativeToolExecutor' because its batch scheduler
;;;;     is a subpath of the same package.  Here the scheduler is part of the tool
;;;;     registry's own system, so the class is exported from there and this system
;;;;     is the mount point only.  The visible behavior is identical: one native
;;;;     executor per deployment, selected by name.

(in-package #:eikonal.harness.core.tool-executor-native)

(cordis:defplugin-class native-tool-executor () ()
  :inject (list +tool-runtime-service-name+))

(defmethod cordis:activate ((plugin native-tool-executor) scope)
  "Select native function calling for the deployment this plugin mounts in.

Upstream's plugin takes no config, because everything it decides is which executor
the scope runs.  A composition that mounts this row and another executor row has
stated two answers, which TOOL-RUNTIME-SET-EXECUTOR refuses."
  (declare (ignore scope))
  (let ((ctx (cordis:lifecycle-plugin-ctx plugin)))
    (cordis:context-effect
     ctx
     (lambda ()
       (tool-runtime-set-executor (cordis:context-get ctx +tool-runtime-service-name+)
                                  (make-native-tool-executor)))
     "toolExecutorNative.apply()")))
