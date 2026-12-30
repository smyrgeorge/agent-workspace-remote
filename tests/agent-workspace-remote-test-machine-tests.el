;;; agent-workspace-remote-test-machine-tests.el --- Tests for the tests' own machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; The machine's image is built though a registry refuses a download, with a
;; stand-in for Docker: on no machine.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)

(defun agent-workspace-remote-test-machine-tests--builds (refused)
  "Build the image twice, Docker refusing the first REFUSED downloads.
How both ended, t or an error's text, and the registries' images asked for."
  (let* ((dir (file-name-as-directory (make-temp-file "docker" t)))
         (docker (expand-file-name "docker" dir))
         (agent-workspace-remote-test-machine--built nil)
         (inhibit-message t)
         (process-environment (cons (concat "DOCKER=" docker) process-environment)))
    (with-temp-file docker
      (insert "#!/bin/sh\ncd \"${0%/*}\" || exit\nfor arg; do case $arg in BASE=*) echo \"${arg#BASE=}\" >>asked ;; esac; done\n"
              (format "[ $(($(wc -l <asked))) -gt %d ] || { echo 'failed to fetch oauth token: denied: Request blocked'; exit 1; }\n"
                      refused)))
    (set-file-modes docker #o755)
    (cl-flet ((build () (condition-case err (progn (agent-workspace-remote-test-machine--build) t)
                          (error (error-message-string err)))))
      (list (build) (build)
            (with-temp-buffer (insert-file-contents (expand-file-name "asked" dir)) (split-string (buffer-string)))))))

(ert-deftest agent-workspace-remote-test-machine/a-download-refused ()
  "Refused by one registry, another has it.  Built, it isn't built again."
  (let ((bases agent-workspace-remote-test-machine--bases))
    (should (equal (agent-workspace-remote-test-machine-tests--builds 0) (list t t (list (car bases)))))
    (should (equal (agent-workspace-remote-test-machine-tests--builds 1) (list t t (seq-take bases 2))))
    (should (equal (agent-workspace-remote-test-machine-tests--builds 3) (list t t (append bases (list (car bases))))))))

(ert-deftest agent-workspace-remote-test-machine/every-download-refused ()
  "It says why, and the next test's machine doesn't try them all again."
  (pcase-let ((`(,first ,second ,asked) (agent-workspace-remote-test-machine-tests--builds 100)))
    (should (string-search "Request blocked" first))
    (should (equal first second))
    (should (= (length asked) (* 2 (length agent-workspace-remote-test-machine--bases))))))

(provide 'agent-workspace-remote-test-machine-tests)
;;; agent-workspace-remote-test-machine-tests.el ends here
