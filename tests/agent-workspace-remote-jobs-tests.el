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

(ert-deftest agent-workspace-remote-jobs/ends-once-its-over ()
  "What says that the command lives ends with the job, its first signal lost.
The command's own functions, in a shell whose `trap' loses what comes in
its first half second."
  (let ((process (make-process
                  :name "hush" :buffer nil :noquery t :connection-type 'pipe
                  :command (list "bash" "-c"
                                 "eval \"$(sed -n -e '/^say_alive() {/,/^}/p' -e '/^beat() {/,/^}/p' \\
 -e '/^hush() {/,/^}/p' -e '/^ended() {/,/^}/p' \"$1\")\"
alive_script() { :; }
on_host() { :; }
trap() { builtin trap '' TERM; sleep 0.5; builtin trap \"$@\"; }
tmp=$2 quiet=420
say_alive && sleep 0.2 && hush"
                                 "bash" agent-workspace-remote-test-command
                                 (make-temp-file (expand-file-name "alive-" agent-workspace-remote-test-tmp) t)))))
    (unwind-protect
        (progn
          (agent-workspace-remote-test-wait (lambda () (not (process-live-p process))) "It goes on")
          (should (eql 0 (process-exit-status process))))
      (delete-process process))))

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

(ert-deftest agent-workspace-remote-jobs/its-reader-pauses ()
  "Its output's reader pauses for longer than the machine waits: it goes on.
So it does when the connections were lost meanwhile."
  (agent-workspace-remote-test-with-machine cut
    (let ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment)))
      (cl-flet ((start (machine)
                  (let* ((default-directory (agent-workspace-remote-test-run--repository "project" "a" "a"))
                         (process-environment (agent-workspace-remote-test-environment
                                               (agent-workspace-remote-test-machine-path machine))))
                    (make-process
                     :name "paused" :buffer (generate-new-buffer " *paused*") :connection-type 'pipe
                     :noquery t :sentinel #'ignore
                     ;; More than a pipe holds.
                     :command (list "sh" "-c" "{ \"$@\" 2>/dev/null; echo \"status $?\"; } | { sleep 40; tail -n 3; }"
                                    "sh" agent-workspace-remote-test-command
                                    "run" "--project" (agent-workspace-remote-test-run--project) "--on" "heavy" "--"
                                    "sh" "-c" "seq 1 200000; sleep 45; echo last")))))
        (let ((runs (list (start (agent-workspace-remote-test-machine)) (start cut))))
          (agent-workspace-remote-test-wait
           (lambda () (not (equal "" (agent-workspace-remote-test-jobs--left cut "sleep 45"))))
           "The job didn't begin")
          ;; Its output is asked for, and blocks the command here.
          (sleep-for 3)
          (agent-workspace-remote-test-machine-exec cut "pkill" "-f" "sshd-session")
          (dolist (run runs)
            (agent-workspace-remote-test-wait (lambda () (not (process-live-p run))) "The command didn't end")
            (while (accept-process-output run 0.05))
            (should (equal "200000\nlast\nstatus 0\n"
                           (with-current-buffer (process-buffer run) (buffer-string))))
            (kill-buffer (process-buffer run))))))))

(provide 'agent-workspace-remote-jobs-tests)
;;; agent-workspace-remote-jobs-tests.el ends here
