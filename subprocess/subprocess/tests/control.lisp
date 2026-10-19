;;;; control.lisp --- the inherited control channel
;;;;
;;;; Port of tests/control.spec.ts.  The original mocks `node:net' and asserts on
;;;; the Socket constructor's arguments; this port cannot mock a descriptor, so
;;;; the case arranges a real pipe on the reserved number instead and asserts on
;;;; the bytes that travel through it.  That is the stronger test of the two: the
;;;; mock proves the constructor was called, and the pipe proves the returned
;;;; stream really is the channel the launch reserved.
;;;;
;;;; The reserved descriptor is process-global, so each case saves whatever was
;;;; on it and puts it back.  Nothing else in this suite opens a descriptor
;;;; between those two points, which is what makes plain CLOSE safe here.

(in-package #:eikonal.harness.subprocess.subprocess/tests)

(in-suite subprocess-suite)

(defun close-descriptor-quietly (fd)
  "Close FD, tolerating one that was already closed."
  (handler-case (sb-posix:close fd)
    (sb-posix:syscall-error () nil)))

(test it-consumes-the-marker-and-opens-the-reserved-descriptor
  (multiple-value-bind (read-fd write-fd) (sb-posix:pipe)
    (let ((input (sb-sys:make-fd-stream read-fd
                                        :input t
                                        :element-type '(unsigned-byte 8)))
          (saved (handler-case (sb-posix:dup +subprocess-control-fd+)
                   (sb-posix:syscall-error () nil)))
          (channel nil))
      (unwind-protect
           (progn
             ;; The launch's side of the agreement: the write end is on the
             ;; reserved number and the marker authorizes its use.
             (sb-posix:dup2 write-fd +subprocess-control-fd+)
             (close-descriptor-quietly write-fd)
             (sb-posix:setenv +subprocess-control-env+ "pipe" 1)
             (setf channel (open-inherited-control-channel))
             ;; The marker is consumed, so a second open has nothing to consume:
             ;; the child is allowed the channel exactly once.
             (is (null (sb-posix:getenv +subprocess-control-env+)))
             (is (signalled-with "subprocess control channel was not inherited"
                                 (lambda () (open-inherited-control-channel))))
             ;; And the stream really is that pipe.
             (write-sequence (sb-ext:string-to-octets "ping" :external-format :utf-8)
                             channel)
             (finish-output channel)
             (let ((buffer (make-array 4 :element-type '(unsigned-byte 8))))
               (is (= 4 (read-sequence buffer input)))
               (is (string= "ping"
                            (sb-ext:octets-to-string buffer :external-format :utf-8)))))
        ;; CLOSE on the channel closes the reserved descriptor; when no channel
        ;; was made, the descriptor holds this case's own duplicate.
        (if channel
            (close channel)
            (close-descriptor-quietly +subprocess-control-fd+))
        (close input)
        (when saved
          (sb-posix:dup2 saved +subprocess-control-fd+)
          (close-descriptor-quietly saved))))))

(test it-refuses-an-absent-marker
  (unwind-protect
       (progn
         (sb-posix:unsetenv +subprocess-control-env+)
         (is (signalled-with "subprocess control channel was not inherited"
                             (lambda () (open-inherited-control-channel))))
         ;; The refusal is typed as well as worded: a caller routes on the code,
         ;; and a refusal from some other layer would read the same to a surface.
         (is (eq :control-channel-not-inherited
                 (handler-case (open-inherited-control-channel)
                   (inherited-control-channel-error (condition)
                     (subprocess-error-code condition)))))
         (is (null (sb-posix:getenv +subprocess-control-env+))))
    (sb-posix:unsetenv +subprocess-control-env+)))

(test it-refuses-an-invalid-marker-and-removes-it
  ;; The refusal is reported by this package because the marker is what this
  ;; package can check; the check runs before the descriptor is touched, so a
  ;; marker that is not the word `pipe' never opens one.  An absent or invalid
  ;; marker still removes whatever it found, so a child that catches this failure
  ;; cannot be made to open the channel on a second attempt.
  (unwind-protect
       (progn
         (sb-posix:setenv +subprocess-control-env+ "invalid" 1)
         (is (signalled-with "subprocess control channel was not inherited"
                             (lambda () (open-inherited-control-channel))))
         (is (null (sb-posix:getenv +subprocess-control-env+))))
    (sb-posix:unsetenv +subprocess-control-env+)))
