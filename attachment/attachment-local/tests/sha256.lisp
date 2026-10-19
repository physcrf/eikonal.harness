;;;; sha256.lisp --- the digest every attachment identity is made of

(in-package #:eikonal.harness.attachment.attachment-local/tests)

(in-suite attachment-local-suite)

(test the-digest-matches-the-published-vectors
  "FIPS 180-4's own examples, which pin the padding and the length field."
  (is (string= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
              (sha256-hex (octets ""))))
  (is (string= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
              (sha256-hex (octets "abc"))))
  (is (string= "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
              (sha256-hex (octets "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")))))

(test a-one-octet-vector-answer-is-the-hex-spelling
  (let ((digest (sha256-octets (octets "abc"))))
    (is (typep digest '(simple-array (unsigned-byte 8) (32))))
    (is (string= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                (octets-to-hex digest)))))

(test the-block-boundaries-pad-correctly
  "A message of exactly 55, 56, 64, and 65 bytes exercises every padding branch."
  (dolist (length '(0 1 55 56 63 64 65 119 120 128))
    (let* ((data (make-array length :element-type '(unsigned-byte 8)
                                    :initial-element (char-code #\a)))
           (one-shot (sha256-hex data))
           (streamed (sha256-finish-hex
                      (sha256-update (make-sha256-state) data))))
      (is (string= one-shot streamed)
          (format nil "~d bytes should digest the same either way" length)))))

(test chunking-does-not-change-the-digest
  (let* ((data (octets "the quick brown fox jumps over the lazy dog"))
         (one-shot (sha256-hex data))
         (state (make-sha256-state)))
    (loop for index from 0 below (length data) by 7
          do (sha256-update state (subseq data index (min (length data) (+ index 7)))))
    (is (string= one-shot (sha256-finish-hex state)))))

(test a-million-a-s
  "The long-message vector, which proves the length field is a 64-bit count."
  (let ((data (make-array 1000000 :element-type '(unsigned-byte 8)
                                   :initial-element (char-code #\a))))
    (is (string= "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
                (sha256-hex data)))))
