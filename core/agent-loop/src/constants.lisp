;;;; constants.lisp --- shared agent-loop scheduler defaults
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/constants.ts).  One value, and it is
;;;; read from three places: the service's own config default, the settings
;;;; section's schema default, and the scheduler cap's resolution.

(in-package #:eikonal.harness.core.agent-loop)

(defparameter +default-max-parallel-tool-calls+ 10
  "Default maximum in-flight parallel-safe calls per agent step.")