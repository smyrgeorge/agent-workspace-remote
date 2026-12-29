;;; agent-workspace-remote-jobs-tests.el --- Tests for Agent workspace remote: a job detached  -*- lexical-binding: t; -*-

;;; Commentary:

;; A job of bin/agent-workspace-remote run has no connection of its own: its
;; output still comes as it's written and whole, and what it leaves behind ends.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(ert-deftest agent-workspace-remote-jobs/much-output ()
  "Megabytes of output come whole, more than are asked for at once."
  (let ((out (agent-workspace-remote-test-run--there
              (agent-workspace-remote-test-run--repository "project" "a" "a") nil "seq" "1" "900000")))
    (should (equal (secure-hash 'md5 out)
                   (secure-hash 'md5 (mapconcat (lambda (i) (format "%d\n" i)) (number-sequence 1 900000) ""))))))

(ert-deftest agent-workspace-remote-jobs/as-it-comes ()
  "Its output is shown while it runs."
  (let ((run (agent-workspace-remote-test-run--start
              (agent-workspace-remote-test-machine)
              (agent-workspace-remote-test-run--repository "project" "a" "a")
              "--" "sh" "-c" "echo one; until [ -e go ] || [ -e \"$HOME/jobs-go\" ]; do sleep 0.1; done; echo two")))
    (agent-workspace-remote-test-run--says run "one\n")
    (should (process-live-p run))
    (agent-workspace-remote-test-run--on-machine (agent-workspace-remote-test-machine) "touch jobs-go")
    (should (equal (plist-get (agent-workspace-remote-test-command-end run) :out) "one\ntwo\n"))))

(ert-deftest agent-workspace-remote-jobs/what-it-leaves ()
  "What the command left in the background: its last output comes too.
What goes on is stopped, and nothing is kept of the job on the machine."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-run--call
               machine dir "--on" "heavy" "--" "sh" "-c"
               "sleep 1801 & (sleep 1; echo late) & echo first; exit 3")))
    (should (equal run '(:status 3 :out "first\nlate\n" :err "")))
    (should (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 1801")))
    (should (equal "." (agent-workspace-remote-test-run--there dir nil "sh" "-c" "cd ../runs && ls | grep -vxF \"$AGENT_WORKSPACE_REMOTE_JOB\"; printf .")))))

(ert-deftest agent-workspace-remote-jobs/its-signals ()
  "The job can handle INT, which a shell's background command can't."
  (should (equal "handled\n" (agent-workspace-remote-test-run--there
                              (agent-workspace-remote-test-run--repository "project" "a" "a") nil
                              "sh" "-c" "trap 'echo handled' INT; kill -INT $$; :"))))

(ert-deftest agent-workspace-remote-jobs/nobody-reads-its-output ()
  "Its output's reader gone, the job is stopped, not run for nothing."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (default-directory dir)
         (process-environment (agent-workspace-remote-test-environment (agent-workspace-remote-test-machine-path machine)))
         (process (make-process
                   :name "piped" :buffer nil :connection-type 'pipe :noquery t
                   :command (list "sh" "-c" "\"$@\" 2>/dev/null | head -n 1" "sh" agent-workspace-remote-test-command
                                  "run" "--project" (agent-workspace-remote-test-run--project) "--on" "heavy" "--"
                                  "sh" "-c" "while echo line; do sleep 0.2; done; : sleep 1901"))))
    (agent-workspace-remote-test-wait (lambda () (not (process-live-p process))) "The command didn't end")
    (agent-workspace-remote-test-jobs--none-left machine "sleep 1901")))

(provide 'agent-workspace-remote-jobs-tests)
;;; agent-workspace-remote-jobs-tests.el ends here
