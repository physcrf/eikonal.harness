(defsystem "eikonal.harness.test-support.system-prompt-testkit"
  :description "Mount helper for the native system-prompt seam"
  :long-description
  "Mount helper for the native system prompt: mounts SYSTEM-PROMPT through the host and provides +SYSTEM-PROMPT-SERVICE-NAME+.  Shared by the seam's own suite and by consumer fixtures."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
