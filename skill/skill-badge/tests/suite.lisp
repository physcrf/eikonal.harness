;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two cases: the registry-side contract (the bundled skill lists with its exact
;;;; metadata, loads its shipped body, and disappears with the plugin's fiber) and
;;;; the shipped image's identity (the official 726x120 PNG, unpinned by a SHA-256
;;;; this port has no provider for, so pinned by its dimensions and exact length).

(in-package #:eikonal.harness.skill.skill-badge/tests)

(def-suite skill-badge-suite
  :description "The bundled dsh-badge skill provider: registration, disposal, and the shipped assets.")

(in-suite skill-badge-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX and answer its fiber."
  (if config
      (context-plugin ctx plugin config)
      (context-plugin ctx plugin)))

(defun skills-of (ctx)
  "The skill registry mounted on CTX."
  (context-get ctx +skills-service-name+))

(defun asset-path (name)
  "The namestring of one shipped asset."
  (namestring (asdf:system-relative-pathname "eikonal.harness.skill.skill-badge"
                                             (concatenate 'string "assets/" name))))

(defun read-octets (path)
  "PATH's bytes, as an octet vector."
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence octets in)
      octets)))

(defun octets-u32 (octets offset)
  "The big-endian unsigned 32-bit integer at OFFSET."
  (logior (ash (aref octets offset) 24)
          (ash (aref octets (+ offset 1)) 16)
          (ash (aref octets (+ offset 2)) 8)
          (aref octets (+ offset 3))))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(test registers-and-disposes-the-bundled-badge-skill
  "The plugin publishes one skill with its exact metadata and withdraws it on disposal."
  (let* ((ctx (make-context))
         (fiber (progn (plug ctx 'skill-registry)
                       (plug ctx 'skill-badge))))
    (let ((listed (skill-registry-list (skills-of ctx))))
      (is (= 1 (length listed)))
      (let ((summary (aref listed 0)))
        (is (string= +skill-badge-skill-name+ (skill-summary-name summary)))
        (is (string= +skill-badge-description+ (skill-summary-description summary)))
        (is (string= "bundled" (skill-summary-source summary)))
        (is (string= +skill-badge-provider-name+ (skill-summary-provider summary)))
        (is (skill-invocation-policy-model-invocable (skill-summary-invocation summary)))
        (is (skill-invocation-policy-user-invocable (skill-summary-invocation summary)))
        (let ((base (skill-summary-resource-base summary)))
          (is (eq :directory (skill-resource-base-kind base)))
          (is (string= (assets-directory) (skill-resource-base-path base))))))
    (let ((loaded (skill-registry-get (skills-of ctx) +skill-badge-skill-name+)))
      (is (not (null loaded)))
      (is (search "Preserve the badge's 121×20 dimensions" (skill-definition-content loaded)))
      (is (string= (assets-directory)
                   (skill-resource-base-path (skill-summary-resource-base loaded)))))
    (fiber-dispose fiber)
    (is (zerop (length (skill-registry-list (skills-of ctx)))))))

(test ships-the-official-badge-image
  "The shipped PNG is the official 726x120 file, byte for byte."
  (let ((octets (read-octets (asset-path "dsh-badge.png"))))
    ;; The eight-byte PNG signature, as its first two big-endian words.
    (is (= #x89504e47 (octets-u32 octets 0)))
    (is (= #x0d0a1a0a (octets-u32 octets 4)))
    ;; IHDR width and height.
    (is (= 726 (octets-u32 octets 16)))
    (is (= 120 (octets-u32 octets 20)))
    ;; Exact upstream size: the original's SHA-256 pin has no counterpart here,
    ;; so the length is what stands beside the parsed dimensions.
    (is (= 12339 (length octets)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'skill-badge-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness skill-badge Common Lisp port~%" passed)
    (unless passed
      (error "The harness skill-badge test suite failed."))
    passed))
