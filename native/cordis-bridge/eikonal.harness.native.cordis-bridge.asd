(defsystem "eikonal.harness.native.cordis-bridge"
  :description "The temporary Cordis-to-host diversion both drivers install"
  :long-description
  "Native services still contain calls to CORDIS:CONTEXT-GET and its siblings,
because their source was ported before the context itself moved.  The native
host does not satisfy those calls, so this system replaces the Cordis entry
points with wrappers that dispatch on the receiver: a host context or fiber runs
on the host, every other value reaches the original function unchanged.

The diversion comes in two shapes.  A plain function (CONTEXT-GET,
CONTEXT-EFFECT, the logger operations, …) is replaced by a wrapper that keeps the
original.  A slot accessor or another generic function (CONTEXT-FIBER,
FIBER-PARENT, …) is extended with a primary method on T instead, so a later
DEFCLASS reload can still ENSURE-GENERIC-FUNCTION it.

This is one walled file because it is the only place that names both containers,
and it exists only until the last service import moves from CORDIS to
EIKONAL.HARNESS.NATIVE.HOST.  BOOT/MINIMAL and BOOT/STANDARD-DRIVER each call
INSTALL-CORDIS-BRIDGE before mounting, because a Cordis reload replaces the
plain-function wrappers."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.host")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "bridge")))))
