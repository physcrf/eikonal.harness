;;;; index.lisp --- the local per-platform process-sandbox provider
;;;;
;;;; Port of `packages/sandbox/sandbox-local/src/index.ts'.  LOCAL-SANDBOX-PROVIDER
;;;; registers as the `sandbox' service, selects this platform's runner chain once,
;;;; wraps an exact argv under the mode's file policy, and carries the selected
;;;; backend's enforcement completeness, denial dialect, and runner-failure rules
;;;; beside the wrap.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   Only the Linux rung is ported, and only its bubblewrap dialect
;;;;     Upstream's `PLATFORM-CHAINS' names `bwrap' then a Landlock launcher on
;;;;     Linux, Seatbelt on darwin, and a restricted-token runner on win32.  The
;;;;     Landlock launcher is an addon (`@deepseek-ai/node-addon-system') with no
;;;;     counterpart here, darwin is not this port's platform, and the port already
;;;;     does not target Windows; so `+PLATFORM-CHAINS+' carries the Linux entry
;;;;     alone.  A platform with no chain answers no runner and fails closed, which
;;;;     is upstream's end state for a platform whose candidates are all unusable.
;;;;
;;;;   The sole candidate is probed anyway
;;;;     Upstream selects a chain of one WITHOUT probing, because probing only
;;;;     arbitrates between competing candidates.  With the Landlock fallback
;;;;     unported, a bwrap that exists but cannot create a namespace would be
;;;;     selected and only fail at spawn time, so this port probes the Linux
;;;;     chain's one candidate and fails closed when the probe refuses.  Upstream's
;;;;     outcome is preserved: bwrap unusable means no runner, and the command
;;;;     never runs unconfined.
;;;;
;;;;   A probe is a bounded spawn through UIOP
;;;;     `spawnSync(program, argv, { timeout, stdio: "ignore" }).status === 0' is
;;;;     UIOP:LAUNCH-PROGRAM plus a bounded wait: the child's streams are
;;;;     discarded, and a runner that overruns the bound is terminated urgently and
;;;;     answers no status.  UIOP:RUN-PROGRAM's own `:timeout' is not used — it
;;;;     does not cut the wait short on this implementation, which would make the
;;;;     bound a comment rather than a limit.
;;;;
;;;;   The policy is a plist and a mode is a keyword
;;;;     `policy.mode' is `(getf policy :mode)', `"workspace-write"' is
;;;;     `:WORKSPACE-WRITE', and the profile builder compares them with EQ.
;;;;
;;;;   Runner facts are plists and vectors
;;;;     `ConfinedArgv' members are read from the plist EIKONAL.HARNESS.SANDBOX.SANDBOX:
;;;;     SANDBOX-CONFINE documents, exactly as the bash-sandbox consumer reads
;;;;     them, and a rule's signature list is a vector.
;;;;
;;;;   The windows-acl grant machinery is not ported
;;;;     `workspaceGrants', `tempCapabilities', the private temp directories, and
;;;;     the dispose effect that revokes them all belong to the win32 rung's ACL
;;;;     runner, which this port does not carry.  The bubblewrap rung owns no
;;;;     server-lifetime state, so the provider registers no disposer.
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with a `:config' validator becomes a plain
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE service: the row's configuration is a
;;;;     constructor argument, ACTIVATE resolves it and fixes the provider's
;;;;     settings, and the provider implements the seam's SANDBOX-CONFINE generic
;;;;     directly.  The class deliberately does NOT inherit the seam's
;;;;     SANDBOX-PROVIDER, which is a `cordis:service'; the composition provides
;;;;     this instance under EIKONAL.HARNESS.SANDBOX.SANDBOX:+SANDBOX-SERVICE-NAME+
;;;;     through the compat adapter's `:provide' alist, the counterpart of the base
;;;;     class's pinned service name.  No body resolves a service through
;;;;     `cordis:context-get'.

(in-package #:eikonal.harness.native.sandbox-local)

;;; ---------------------------------------------------------------------------
;;; Shared spellings
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters STRING-TRIM strips where the original calls `trim()'.

JavaScript trims a wider class, including `\\v', `\\f', and Unicode spaces.  A
signature made only of those characters is blank under this set only when it is
also blank there, which is the outcome the original reaches; the sibling module
records the same reading.")

;;; ---------------------------------------------------------------------------
;;; The runner vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +platform-chains+ '((:linux :bwrap))
  :test #'equalp
  :documentation "The runner chain per platform, in preference order.

Upstream maps linux to `bwrap' then `landlock', darwin to `seatbelt', and win32 to
`windows-acl'; only the Linux rung is ported (see the file header), so only it is
carried.  A platform absent from this list has no chain and confines nothing.

The runner names are keywords, like every other part of this seam's vocabulary: a
`Runner' is the closed union upstream spells `'bwrap' | 'landlock' | 'seatbelt' |
'windows-acl'', and the port spells a TS string-literal union as keywords so that
`case' and plain `assoc' can dispatch by EQL (see EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY's
header for the same reading of the mode union).  The chain's runners are the keys
of +STATIC-ENFORCEMENT+, +DENIAL-SIGNATURES+, and +RUNNER-FAILURE-RULES+, and
%PROBE-RUNNER / %RUNNER-ARGV dispatch on them.")

(alexandria:define-constant +static-enforcement+ '((:bwrap . :full))
  :test #'equalp
  :documentation "The enforcement table upstream consults for a candidate selected WITHOUT a probe.

bubblewrap governs every promised file effect by construction — the whole host is
read-only and a mode's writes are exactly the mounts it adds — so the claim is a
profile fact rather than a probe report.  THIS PORT PROBES EVERY RUNG, INCLUDING A
SOLE CANDIDATE (see the file header), so the run-time claim comes from
%PROBE-RUNNER, whose passing `bwrap' answers the same `:FULL' this table holds.
The table is kept for the vocabulary's totality — every chained runner must appear
here, which the suite asserts — rather than read on the wrap path.")

(alexandria:define-constant +denial-signatures+ '((:bwrap . #("read-only file system"))
    (:runner-command . #("read-only file system" "permission denied")))
  :test #'equalp
  :documentation "The denial dialect each runner's kernel speaks.

The case-insensitive stderr substrings a file effect denied by this backend
produces: EROFS text under bubblewrap's read-only binds, and both that and EACCES
for a custom runner, whose own kernel is unknown to this provider.")

(alexandria:define-constant +runner-failure-rules+ '((:bwrap . #((:fatal-signatures #("bwrap: ")))))
  :test #'equalp
  :documentation "Runner-owned fatal diagnostics, per rung.

Bubblewrap's current fatal paths exit 1, but its public contract does not reserve
that status, so the rule is signature-only.  A custom runner's rule is built from
its configured signatures instead, which is why `:runner-command' has no entry
here.")

(alexandria:define-constant +default-probe-timeout-ms+ 5000
  :test #'equalp
  :documentation "The default bound on each functional probe, matching upstream's 5s.")

(defun platform ()
  "This host's platform keyword, the counterpart of Node's `process.platform'.

The answers are the three upstream names.  A host that is none of them answers
`:UNKNOWN', which has no chain and therefore fails closed."
  (cond ((member :linux *features*) :linux)
        ((member :darwin *features*) :darwin)
        ((member :win32 *features*) :win32)
        (t :unknown)))

(defun platform-runner-chain (provider)
  "The runner chain this host's platform names, in preference order, or NIL.

The provider's `:CHAIN' and `:PLATFORM' internals override the host's answer, which
is the test seam; they are what lets a case pin a chain without depending on the
host it runs on."
  (let ((internals (local-sandbox-provider-internals provider)))
    (or (getf internals :chain)
        (cdr (assoc (or (getf internals :platform) (platform))
                    +platform-chains+
                    :test #'eq)))))

;;; ---------------------------------------------------------------------------
;;; The functional probe
;;; ---------------------------------------------------------------------------

(defun probe-status (argv timeout-ms)
  "Spawn ARGV and answer its exit status, or NIL when it never ran to completion.

ARGV is a vector of strings, and the child's streams are discarded — upstream's
`stdio: \"ignore\"'.  A program that cannot be spawned, a run that overruns
TIMEOUT-MS, and a status the implementation does not report all answer NIL, which
collapses exactly the outcomes `spawnSync(...).status === 0' collapses.  An
overtunning runner is terminated urgently, so a bounded probe leaves no process
behind."
  (let ((process (handler-case
                     (uiop:launch-program (coerce argv 'list)
                                          :output nil :error-output nil)
                   (error () nil))))
    (when process
      (let ((limit (+ (get-internal-real-time)
                      (* (/ timeout-ms 1000) internal-time-units-per-second))))
        (loop
          (unless (uiop:process-alive-p process)
            (return (uiop:wait-process process)))
          (when (> (get-internal-real-time) limit)
            (ignore-errors (uiop:terminate-process process :urgent t))
            (ignore-errors (uiop:wait-process process))
            (return nil))
          (sleep 0.01))))))

(defun default-probe-bwrap (timeout-ms)
  "Probe whether `bwrap' can create the read-only profile on this host.

The real read-only profile is applied around `true': exit zero means the kernel
accepted the profile, and a missing `bwrap', a host without unprivileged user
namespaces, and a bound overrun all answer NIL.  Answers a boolean, which is what
upstream's `status === 0' answers."
  (eql 0 (probe-status (coerce (append (list "bwrap")
                                       (bwrap-profile-args (list :mode :read-only
                                                                 :workspace-root "/"))
                                       (list "--" "true"))
                                'vector)
                       timeout-ms)))

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :runner-command
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          #())
         :runner-failure-signatures
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          #())
         :probe-timeout-ms
         (schemastery:schema-default (schemastery:schema-natural)
                                     +default-probe-timeout-ms+)))
  "The provider's configuration shape.

A custom runner argv and the failure signatures that recognise its own failures
default to empty, which means the platform chain decides; the probe bound defaults
to upstream's five seconds.")

(defun validate-config (config)
  "Validate CONFIG against the provider's schema, for its configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun assert-probe-timeout (value)
  "Refuse VALUE unless it is a positive finite number.

The schema already refuses a negative or fractional bound; this adds the zero the
schema admits and the non-finite floats it cannot see, which is the pair
upstream's `assertPositiveFinite' adds beside `z.natural()'.  Signals
INVALID-PROBE-TIMEOUT-ERROR, whose report names the caller-facing field."
  (unless (and (realp value)
               (or (not (floatp value))
                   (and (not (sb-ext:float-nan-p value))
                        (not (sb-ext:float-infinity-p value))))
               (plusp value))
    (error 'invalid-probe-timeout-error))
  value)

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer the settings ACTIVATE applies.

The plugin channel's `:config' validator ran VALIDATE-CONFIG before activation;
here ACTIVATE runs the same schema before the first wrap, then the cross-field
checks a schema cannot state.  The custom runner and its failure signatures are
validated together, because each half without the other is unusable: a runner
whose failures cannot be recognised would let a broken sandbox pass for a denied
command.  Signals a refusal before any slot is written, so a failed mount leaves
no half-configured provider behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    (let ((runner (getf validated :runner-command))
          (signatures (getf validated :runner-failure-signatures))
          (timeout (getf validated :probe-timeout-ms)))
      (when (and (zerop (length runner)) (plusp (length signatures)))
        (error 'runner-signatures-without-runner-error))
      (when (and (plusp (length runner)) (zerop (length signatures)))
        (error 'runner-without-signatures-error))
      (dolist (signature (coerce signatures 'list))
        (when (or (zerop (length (string-trim +whitespace+ signature)))
                  (find #\Return signature)
                  (find #\Newline signature))
          (error 'invalid-runner-signature-error)))
      (assert-probe-timeout timeout)
      (list :runner-command (if (plusp (length runner)) runner nil)
            :runner-failure-signatures signatures
            :probe-timeout-ms timeout))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service local-sandbox-provider
    (:documentation
     "The local process-sandbox backend, the native implementation of the `sandbox'
seam.

It selects this platform's runner chain once — the verdict is cached for the
service's lifetime, as upstream caches it — and wraps every execution under the
policy it is handed.  A host with no usable runner fails closed with
SANDBOX_UNAVAILABLE when a wrap is attempted, so a command never runs unconfined.

CONFIGURATION is the row's own configuration plist: `:RUNNER-COMMAND' is a custom
runner argv, an operator assertion spawned with a bwrap-compatible profile and
recognised by the configured `:RUNNER-FAILURE-SIGNATURES' rather than by a probe;
`:PROBE-TIMEOUT-MS' bounds each functional probe.  INTERNALS carries the test seam
(`:PLATFORM', `:CHAIN', `:PROBE-BWRAP'), the counterpart of upstream's `internals'.

ACTIVATE resolves the configuration before any wrap, so an unusable pair fails the
mount rather than the first command.  The class implements the seam's
SANDBOX-CONFINE generic directly; it does not inherit SANDBOX-PROVIDER because
that class is a `cordis:service', and the composition provides this instance under
EIKONAL.HARNESS.SANDBOX.SANDBOX:+SANDBOX-SERVICE-NAME+ instead.")
  ((configuration :initarg :configuration :initform nil
                  :reader local-sandbox-provider-configuration)
   (runner-command :initform nil
                   :accessor local-sandbox-provider-runner-command)
   (configured-runner-failure-signatures
    :initform #()
    :accessor local-sandbox-provider-configured-runner-failure-signatures)
   (probe-timeout-ms :initform +default-probe-timeout-ms+
                     :accessor local-sandbox-provider-probe-timeout-ms)
   (selected-runner :initform :unset
                    :accessor local-sandbox-provider-selected-runner)
   (internals :initarg :internals :initform nil
              :accessor local-sandbox-provider-internals)))

(defmethod activate ((provider local-sandbox-provider))
  "Resolve CONFIGURATION and fix the provider's settings for its lifetime.

The configuration is resolved before a slot is written, so a refused
custom-runner pair or probe bound leaves the provider unactivated and the mount
fails.  A fresh activation resets the cached chain verdict, because the
configuration may have changed the runner selection consults."
  (let ((resolved (resolve-configuration
                   (local-sandbox-provider-configuration provider))))
    (setf (local-sandbox-provider-runner-command provider)
          (getf resolved :runner-command)
          (local-sandbox-provider-configured-runner-failure-signatures provider)
          (getf resolved :runner-failure-signatures)
          (local-sandbox-provider-probe-timeout-ms provider)
          (getf resolved :probe-timeout-ms)
          (local-sandbox-provider-selected-runner provider)
          :unset)
    provider))

(defmethod deactivate ((provider local-sandbox-provider))
  "Release nothing: the provider owns no registration.

The compat adapter withdraws the service key it provided, and the bubblewrap rung
owns no server-lifetime state (see the file header), so this is the native
service protocol's counterpart of the source's absent dispose effect."
  (declare (ignore provider))
  (values))

;;; ---------------------------------------------------------------------------
;;; Runner selection
;;; ---------------------------------------------------------------------------

(defun %probe-runner (provider runner)
  "One rung's functional probe: `:FULL' when it is usable, NIL when it is not.

`bwrap' is the only ported rung, so it is the only case; a runner this file does
not know about is not selectable and answers NIL rather than being trusted."
  (case runner
    (:bwrap (if (%probe-bwrap provider) :full nil))
    (t nil)))

(defun %probe-bwrap (provider)
  "Whether bubblewrap can create its profile, through the provider's seam or the real probe."
  (let ((probe (getf (local-sandbox-provider-internals provider) :probe-bwrap)))
    (if probe
        (funcall probe)
        (default-probe-bwrap
         (local-sandbox-provider-probe-timeout-ms provider)))))

(defun %chain-verdict (provider)
  "Walk this platform's chain and answer the first usable rung, or `:UNAVAILABLE'.

Answers `(:RUNNER KEYWORD :ENFORCEMENT KEYWORD)', the shape upstream's
`chainVerdict' answers.  Unlike upstream, even a chain of one is probed; see the
file header."
  (let ((chain (platform-runner-chain provider)))
    (loop for runner in chain
          for enforcement = (%probe-runner provider runner)
          when enforcement
            return (list :runner runner :enforcement enforcement)
          finally (return :unavailable))))

(defun %select-runner (provider mode)
  "The cached chain verdict for PROVIDER, or the fail-closed error for MODE.

The verdict is resolved once and cached for the service's lifetime, which is
upstream's `selectedRunner ??= this.chainVerdict()'.  An unusable host keeps
answering the refusal on every call, because caching the verdict must not turn a
refusal into a wrap."
  (let ((cached (local-sandbox-provider-selected-runner provider)))
    (when (eq cached :unset)
      (setf cached (%chain-verdict provider)
            (local-sandbox-provider-selected-runner provider) cached))
    (when (eq cached :unavailable)
      (error (make-sandbox-unavailable-error mode)))
    cached))

(defun %runner-argv (runner policy)
  "The selected rung's runner invocation — program plus profile arguments — for POLICY."
  (case runner
    (:bwrap (cons "bwrap" (bwrap-profile-args policy)))
    (t (assert-never runner))))

(defun %concat-argv (&rest pieces)
  "PIECES concatenated into one argv vector of strings.

A piece may be a list or a vector; the seam's ARGV is a vector, which is why the
answer is one."
  (coerce (loop for piece in pieces append (coerce piece 'list)) 'vector))

;;; ---------------------------------------------------------------------------
;;; The wrap
;;; ---------------------------------------------------------------------------

(defmethod sandbox-confine ((provider local-sandbox-provider) argv policy
                            &optional signal)
  "Wrap ARGV in the selected runner's invocation for POLICY, with its facts.

The answer is the seam's `ConfinedArgv' plist.  A configured custom runner is used
verbatim, with full enforcement asserted and its own signatures — the operator's
assertion, which skips selection and probes — and otherwise the platform chain
decides, failing closed when it has no usable rung.  SIGNAL is the caller's
cancellation signal, checked before anything else: upstream's first step in
`confine' is `signal?.throwIfAborted()', and a cancelled caller must not pay for a
runner probe (seconds long on a cold machine)."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" reason))))
  ;; Upstream's next step in `confine' is
  ;; `policy = { ...policy, workspaceRoot: canonicalPath(policy.workspaceRoot) }':
  ;; the grant must name the path the kernel resolves, not the caller's spelling.
  ;; The seam documents the policy as fully specified, but its one producer
  ;; (EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY) deliberately PRESERVES the root's spelling, so
  ;; the resolution happens here — the same place the original does it.  A copy
  ;; keeps the caller's plist intact.
  (let ((policy (copy-list policy)))
    (setf (getf policy :workspace-root)
          (canonical-path (getf policy :workspace-root))
          ;; 额外可写根和 workspace root 同样处理：bwrap 的 bind 两侧都按内核
          ;; 解析后的真实路径给，符号链接拼写会 bind 到空目录。
          (getf policy :extra-roots)
          (mapcar #'canonical-path (getf policy :extra-roots)))
    (let ((runner-command (local-sandbox-provider-runner-command provider)))
      (if runner-command
          (list :argv (%concat-argv runner-command
                                    (bwrap-profile-args policy)
                                    #("--")
                                    argv)
                :enforcement :full
                :denial-signatures (cdr (assoc :runner-command +denial-signatures+))
                :runner-failure-rules
                (vector (list :fatal-signatures
                              (local-sandbox-provider-configured-runner-failure-signatures
                               provider))))
          (let* ((selected (%select-runner provider (getf policy :mode)))
                 (runner (getf selected :runner)))
            (list :argv (%concat-argv (%runner-argv runner policy) #("--") argv)
                  :enforcement (getf selected :enforcement)
                  :denial-signatures (cdr (assoc runner +denial-signatures+))
                  :runner-failure-rules (cdr (assoc runner +runner-failure-rules+))))))))
