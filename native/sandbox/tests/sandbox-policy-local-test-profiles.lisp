;;;; profiles.lisp --- the bubblewrap profile cases

(in-package #:eikonal.harness.native.sandbox-local/tests)

(in-suite sandbox-local-suite)

(test read-only-binds-the-host-read-only-and-grants-nothing
  (is (same (list "--ro-bind" "/" "/"
                  "--dev" "/dev"
                  "--unshare-ipc"
                  "--unshare-pid"
                  "--unshare-net"
                  "--proc" "/proc"
                  "--tmpfs" "/run"
                  "--tmpfs" "/tmp/.X11-unix"
                  "--new-session"
                  "--die-with-parent")
            (bwrap-profile-args (list :mode :read-only
                                      :workspace-root "/workspace")))))

(test workspace-write-adds-the-ephemeral-tmp-and-the-workspace-bind
  (is (same (list "--ro-bind" "/" "/"
                  "--dev" "/dev"
                  "--unshare-ipc"
                  "--unshare-pid"
                  "--unshare-net"
                  "--proc" "/proc"
                  "--tmpfs" "/run"
                  "--tmpfs" "/tmp/.X11-unix"
                  "--new-session"
                  "--die-with-parent"
                  "--tmpfs" "/tmp"
                  "--bind" "/ws" "/ws")
            (bwrap-profile-args (list :mode :workspace-write
                                      :workspace-root "/ws")))))

(test the-grants-follow-the-shared-prefix-and-name-the-root-as-spelled
  (let ((args (bwrap-profile-args (list :mode :workspace-write
                                        :workspace-root "/a root with spaces"))))
    ;; The grants are the arguments after the shared prefix:
    ;; `--tmpfs /tmp' then `--bind ROOT ROOT'.
    (is (equal (list "--tmpfs" "/tmp")
               (subseq args (- (length args) 5) (- (length args) 3))))
    (is (equal (list "--bind" "/a root with spaces" "/a root with spaces")
               (subseq args (- (length args) 3))))
    (loop for index from 0 below (length args)
          do (is (stringp (nth index args))))))

(test danger-full-access-grants-nothing-because-the-consumer-bypasses-it
  (is (same (bwrap-profile-args (list :mode :read-only :workspace-root "/ws"))
            (bwrap-profile-args (list :mode :danger-full-access
                                      :workspace-root "/ws")))))

(test every-chained-runner-carries-its-enforcement-and-its-denial-dialect
  (dolist (entry +platform-chains+)
    (dolist (runner (cdr entry))
      (is (assoc runner +static-enforcement+))
      (is (assoc runner +denial-signatures+))
      (is (assoc runner +runner-failure-rules+)))))

(test the-host-platform-is-one-of-the-known-names
  (is (member (platform) '(:linux :darwin :win32 :unknown))))

(test workspace-write-binds-extra-write-roots-read-write-after-the-workspace
  (let ((args (bwrap-profile-args (list :mode :workspace-write
                                        :workspace-root "/ws"
                                        :extra-roots '("/extra/one" "/extra/two")))))
    (is (equal (list "--bind" "/extra/one" "/extra/one"
                     "--bind" "/extra/two" "/extra/two")
               (last args 6)))
    ;; the workspace bind still comes first, so a grant list stays readable.
    (is (equal (list "--tmpfs" "/tmp" "--bind" "/ws" "/ws")
               (subseq args (- (length args) 11) (- (length args) 6))))))

(test every-sandboxed-profile-unshares-the-network
  ;; RH1.4 red-team unit: the argv itself must carry --unshare-net and must
  ;; never opt back into the host network.
  (dolist (mode '(:read-only :workspace-write))
    (let ((args (bwrap-profile-args (list :mode mode :workspace-root "/ws"))))
      (is (member "--unshare-net" args :test #'string=)
          "~a must unshare the network" mode)
      (is (not (member "--share-net" args :test #'string=))
          "~a must not share the host network" mode))))


(defun eikonal.harness.native.sandbox-policy/tests::run-tests ()
  "Run the policy and local sandbox suites."
  (let ((policy (run 'eikonal.harness.native.sandbox-policy/tests::sandbox-policy-suite))
        (local (run 'eikonal.harness.native.sandbox-policy/tests::sandbox-local-suite)))
    (explain! policy)
    (explain! local)
    (unless (and (results-status policy) (results-status local))
      (error "sandbox tests failed."))))
