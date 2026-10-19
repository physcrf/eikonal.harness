;;;; github-connection.lisp --- the pre-install GitHub reachability check

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(test only-github-repositories-are-checked
  (flet ((target (kind spec host)
           (github-check-target (list :kind kind :spec spec :host host))))
    ;; An npm package and a local path are pnpm's business.
    (is (null (target :registry "tool-web@^2" nil)))
    (is (null (target :path "/work/pkg" nil)))
    ;; A git spec on another host is not a GitHub check.
    (is (null (target :git "git@gitlab.com:x/y.git" "gitlab.com")))
    ;; GitHub, one of its subdomains, and a port suffix are checked.
    (is (equal "https://github.com/x/y"
               (target :git "github:x/y" "github.com")))
    (is (equal "https://github.com/x/y"
               (target :git "github:x/y#main" "github.com:443")))
    (is (equal "https://gist.github.com/x/y"
               (target :git "gist:x/y" "gist.github.com")))
    (is (equal "https://github.com/x/y"
               (target :git "git+https://github.com/x/y" "github.com")))))

(test the-check-refuses-to-authenticate-or-prompt
  (is (equal '("git" "-c" "credential.helper=" "ls-remote" "--"
               "https://github.com/x/y" "HEAD")
             (github-check-argv "https://github.com/x/y")))
  ;; The environment clears every prompting channel.
  (let ((prompt (cdr (assoc "GIT_TERMINAL_PROMPT" +github-check-environment+ :test #'equal)))
        (askpass (cdr (assoc "GIT_ASKPASS" +github-check-environment+ :test #'equal)))
        (ssh-askpass (cdr (assoc "SSH_ASKPASS" +github-check-environment+ :test #'equal)))
        (locale (cdr (assoc "LC_ALL" +github-check-environment+ :test #'equal))))
    (is (equal "0" prompt))
    (is (equal "" askpass))
    (is (equal "" ssh-askpass))
    (is (equal "C" locale))))

(test a-host-is-compared-without-its-port-or-case
  (is (github-host-p "github.com"))
  (is (github-host-p "GitHub.COM"))
  (is (github-host-p "api.github.com"))
  (is (github-host-p "github.com:22"))
  (is (not (github-host-p "github.com.evil.example")))
  (is (not (github-host-p "notgithub.com"))))
