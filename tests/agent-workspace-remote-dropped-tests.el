;;; agent-workspace-remote-dropped-tests.el --- Tests for Agent workspace remote: the connection drops  -*- lexical-binding: t; -*-

;;; Commentary:

;; A job of bin/agent-workspace-remote run goes on when the connection drops,
;; its output here once and whole; the machine stops it if the connection stays
;; lost.  On containers whose network is cut.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(ert-deftest agent-workspace-remote-dropped/the-connection-comes-back ()
  "The network cut for a while: the whole output, once, and the status.
Of a job that ends meanwhile, its files too, and of one that goes on."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           (count (concat "i=0; while [ $i -lt $1 ]; do i=$((i + 1)); echo \"out $i\"; echo \"err $i\" >&2;"
                          " sleep 0.1; done; echo made >made; exit $2"))
           (runs (mapcar (lambda (args)
                           (apply #'agent-workspace-remote-test-run--start machine
                                  (agent-workspace-remote-test-run--repository "project" "a" "a")
                                  "--get" "made" "--" "sh" "-c" count "sh" args))
                         '(("40" "7") ("180" "0")))))
      (dolist (run runs) (agent-workspace-remote-test-run--says run "out 5\n"))
      (agent-workspace-remote-test-jobs--network machine "down")
      (dolist (run runs)
        (agent-workspace-remote-test-wait
         (lambda () (string-match-p "the connection to buildbox was lost; trying again for 5 minutes"
                                    (agent-workspace-remote-test-command-err run)))
         "The lost connection wasn't seen"))
      ;; The first has ended there.
      (sleep-for 3)
      (agent-workspace-remote-test-jobs--network machine "up")
      (cl-loop for run in runs
               for (lines status) in '((40 7) (180 0))
               for dir = (process-get run 'dir)
               for end = (agent-workspace-remote-test-command-end run)
               do (should (equal (plist-get end :status) status))
               do (should (equal (split-string (plist-get end :out) "\n" t)
                                 (cl-loop for i from 1 to lines collect (format "out %d" i))))
               do (should (equal (agent-workspace-remote-test-jobs--lines (plist-get end :err) "err ")
                                 (cl-loop for i from 1 to lines collect (format "err %d" i))))
               do (should (string-match-p "buildbox: connected again" (plist-get end :err)))
               do (should (file-exists-p (expand-file-name "made" dir)))))))

(ert-deftest agent-workspace-remote-dropped/the-connection-stays-lost ()
  "The network cut for longer than it's tried again: 125, saying so.
The machine stops the job, all of it, by itself."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           (process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=15" process-environment))
           (run (agent-workspace-remote-test-run--start
                 machine (agent-workspace-remote-test-run--repository "project" "a" "a")
                 "--" "sh" "-c" (agent-workspace-remote-test-jobs--family 1501))))
      (agent-workspace-remote-test-run--says run "started")
      (agent-workspace-remote-test-jobs--network machine "down")
      (let ((end (agent-workspace-remote-test-command-end run)))
        (should (equal (list 125 "started\n") (list (plist-get end :status) (plist-get end :out))))
        (should (string-match-p "the connection to buildbox was lost, and didn't come back in 15 seconds: the command may still run there"
                                (plist-get end :err))))
      (agent-workspace-remote-test-jobs--none-left machine "sleep 1501"))))

(ert-deftest agent-workspace-remote-dropped/the-machine-restarted ()
  "The machine restarted while the job runs: 125, as its end isn't known."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           (run (agent-workspace-remote-test-run--start
                 machine (agent-workspace-remote-test-run--repository "project" "a" "a")
                 "--" "sh" "-c" "echo started; sleep 300")))
      (agent-workspace-remote-test-run--says run "started")
      (agent-workspace-remote-test-machine-restart started)
      (agent-workspace-remote-test-ends (agent-workspace-remote-test-command-end run) 125
                                        "buildbox: the command is gone, and how it ended isn't known"))))

(provide 'agent-workspace-remote-dropped-tests)
;;; agent-workspace-remote-dropped-tests.el ends here
