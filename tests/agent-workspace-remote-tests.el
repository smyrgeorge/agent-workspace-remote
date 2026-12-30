;;; agent-workspace-remote-tests.el --- Tests for Agent workspace remote: the package  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote.el: the package loads, Agent workspace with it, its
;; customization group in Agent workspace's, and its header names what it's
;; built on.  Each package file has a test file of its own.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'lisp-mnt)

(defvar agent-workspace-agent-runs-on-function)
(defvar agent-workspace-runs-on-function)
(defvar agent-workspace-work-elsewhere-functions)
(defvar agent-workspace-repository-elsewhere-functions)

(ert-deftest agent-workspace-remote/loads-with-agent-workspace ()
  "The package loads, and Agent workspace with it: it's built on it."
  (should (featurep 'agent-workspace-remote))
  (should (featurep 'agent-workspace)))

(ert-deftest agent-workspace-remote/runs-a-flows-commands ()
  "Loaded, it's what runs a command of a flow on a machine, defined by then."
  (should (equal (bound-and-true-p agent-workspace-runs-on-function) 'agent-workspace-remote--flow-command))
  (should (fboundp 'agent-workspace-remote--flow-command)))

(ert-deftest agent-workspace-remote/runs-the-agents ()
  "Loaded, it's what prepares an agent's place on a machine, defined by then."
  (should (equal (bound-and-true-p agent-workspace-agent-runs-on-function) 'agent-workspace-remote--agent-place))
  (should (fboundp 'agent-workspace-remote--agent-place)))

(ert-deftest agent-workspace-remote/a-function-set-before-stays ()
  "Loaded, it leaves what runs a flow's commands or an agent already.
It sets it if nil."
  (cl-letf (((symbol-function 'agent-workspace-pane-add) #'ignore))
    (dolist (case '((nil agent-workspace-remote--flow-command agent-workspace-remote--agent-place) (ignore ignore ignore)))
      (let ((agent-workspace-runs-on-function (car case))
            (agent-workspace-agent-runs-on-function (car case)))
        (load (expand-file-name "agent-workspace-remote.el" agent-workspace-remote-test-root) nil t t)
        (should (equal (list agent-workspace-runs-on-function agent-workspace-agent-runs-on-function) (cdr case)))))))

(ert-deftest agent-workspace-remote/says-where-work-is ()
  "Loaded, it says which agents' work is on a machine, defined by then.
So it is when it's loaded again over a version that didn't, or whatever runs
the agents."
  (should (fboundp 'agent-workspace-remote--work-elsewhere))
  (cl-letf (((symbol-function 'agent-workspace-pane-add) #'ignore))
    (dolist (place '(nil agent-workspace-remote--agent-place ignore))
      (let ((agent-workspace-runs-on-function nil)
            (agent-workspace-agent-runs-on-function place)
            (agent-workspace-work-elsewhere-functions nil)
            (agent-workspace-repository-elsewhere-functions nil))
        (load (expand-file-name "agent-workspace-remote.el" agent-workspace-remote-test-root) nil t t)
        (should (equal agent-workspace-work-elsewhere-functions '(agent-workspace-remote--work-elsewhere)))
        (should (equal agent-workspace-repository-elsewhere-functions
                       '(agent-workspace-remote--repository-elsewhere)))))))

(ert-deftest agent-workspace-remote/unloaded ()
  "Unloaded, no flow's command nor agent is run by it; by another package still."
  (cl-letf (((symbol-function 'agent-workspace-pane-remove) #'ignore))
    (dolist (case '((agent-workspace-remote--flow-command agent-workspace-remote--agent-place nil) (ignore ignore ignore)))
      (let ((agent-workspace-runs-on-function (car case))
            (agent-workspace-agent-runs-on-function (cadr case))
            (agent-workspace-work-elsewhere-functions '(agent-workspace-remote--work-elsewhere ignore))
            (agent-workspace-repository-elsewhere-functions '(agent-workspace-remote--repository-elsewhere ignore)))
        (should-not (agent-workspace-remote-unload-function))
        (should (equal agent-workspace-work-elsewhere-functions '(ignore)))
        (should (equal agent-workspace-repository-elsewhere-functions '(ignore)))
        (should (equal (list agent-workspace-runs-on-function agent-workspace-agent-runs-on-function)
                       (make-list 2 (nth 2 case))))))))

(ert-deftest agent-workspace-remote/its-group-in-agent-workspaces ()
  "Its customization group is found from Agent workspace's."
  (should (member '(agent-workspace-remote custom-group)
                  (get 'agent-workspace 'custom-group))))

(ert-deftest agent-workspace-remote/package-requires ()
  "Its Package-Requires: Emacs 29.1 and Agent workspace, nothing else.
Agent UI and agent-shell come with Agent workspace."
  (let ((requires (with-temp-buffer
                    (insert-file-contents
                     (expand-file-name "agent-workspace-remote.el" agent-workspace-remote-test-root))
                    (car (read-from-string (lm-header "Package-Requires"))))))
    (should (equal (mapcar #'car requires) '(emacs agent-workspace)))
    (should (equal (cadr (assq 'emacs requires)) "29.1"))))

(ert-deftest agent-workspace-remote/a-write-to-a-program-that-ended ()
  "It's an error in the tests' Emacs, as in yours, and doesn't end it.
What Emacs starts isn't made to ignore PIPE by that (scripts/test.sh)."
  (let ((process (make-process :name "deaf" :connection-type 'pipe :noquery t
                               :command '("sh" "-c" "exec <&-; echo closed; exec sleep 30")
                               :filter (lambda (process _text) (process-put process 'closed t)))))
    (unwind-protect
        (progn
          (while (not (process-get process 'closed)) (accept-process-output process 0.1))
          (should-error (process-send-string process "a line\n")))
      (delete-process process)))
  (should (equal (shell-command-to-string "sh -c 'kill -s PIPE $$; echo ignored' 2>/dev/null") "")))

(ert-deftest agent-workspace-remote/a-test-file-for-each-package-file ()
  "Each package file X.el has its tests in tests/X-tests.el."
  (let ((files (remove "agent-workspace-remote-autoloads.el"
                       (directory-files agent-workspace-remote-test-root nil
                                        "\\`agent-workspace-remote.*\\.el\\'"))))
    (should (member "agent-workspace-remote.el" files))
    (should-not (seq-remove
                 (lambda (file)
                   (file-exists-p (expand-file-name (concat (file-name-base file) "-tests.el")
                                                    agent-workspace-remote-test-dir)))
                 files))))

(provide 'agent-workspace-remote-tests)
;;; agent-workspace-remote-tests.el ends here
