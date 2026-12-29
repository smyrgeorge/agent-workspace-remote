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
The machine stops the job, all of it, by itself.  Its shell there, which has
the folder's copy, ends as the job does, and doesn't count the silence anew: nor
does that of a job that ended by itself meanwhile."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           ;; The machine waits for twice that.
           (process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=25" process-environment))
           (runs (mapcar (lambda (script)
                           (agent-workspace-remote-test-run--start
                            machine (agent-workspace-remote-test-run--repository "project" "a" "a")
                            "--" "sh" "-c" script))
                         (list (agent-workspace-remote-test-jobs--family 1501)
                               "echo started; sleep 30; exit 3")))
           cut)
      (dolist (run runs) (agent-workspace-remote-test-run--says run "started"))
      (agent-workspace-remote-test-jobs--network machine "down")
      (setq cut (float-time))
      (dolist (run runs)
        (let ((end (agent-workspace-remote-test-command-end run)))
          (should (equal (list 125 "started\n") (list (plist-get end :status) (plist-get end :out))))
          (should (string-match-p "the connection to buildbox was lost, and didn't come back in 25 seconds: the command may still run there"
                                  (plist-get end :err)))))
      (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
      ;; Counted anew, it's 75 seconds at least.
      (should (< (- (float-time) cut) 68))
      (should (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 1501")))
      ;; For a command here that comes back.
      (should (equal '("3" "silent")
                     (sort (split-string (agent-workspace-remote-test-run--on-machine
                                          machine "cat .cache/agent-workspace-remote/*/runs/*/status"))
                           #'string<))))))

(ert-deftest agent-workspace-remote-dropped/the-copy-taken-meanwhile ()
  "Asleep for so long that another job took the copy: 125, its end not known.
It isn't said that the command didn't run."
  (agent-workspace-remote-test-with-machine machine
    (let* ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment))
           (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
           (run (agent-workspace-remote-test-run--start machine dir "--" "sh" "-c" "echo started; sleep 2001")))
      (cl-flet ((all-of-it (signal)
                  (agent-workspace-remote-test-machine-call
                   "/bin/kill" (concat "-" signal) "--" (format "-%d" (process-id run)))))
        (agent-workspace-remote-test-run--says run "started")
        (all-of-it "STOP")
        (unwind-protect
            (progn
              ;; Its lock's connection, which the machine would give 2 minutes.
              (agent-workspace-remote-test-machine-exec machine "pkill" "-f" "aw-remote-lock-")
              (agent-workspace-remote-test-ends
               (agent-workspace-remote-test-command-end
                (agent-workspace-remote-test-run--start machine dir "--" "true"))
               0 "waiting for another job of this folder"))
          (all-of-it "CONT")))
      (let ((end (agent-workspace-remote-test-command-end run)))
        (should (equal (list 125 "started\n") (list (plist-get end :status) (plist-get end :out))))
        (should (string-match-p "buildbox: the command is gone, and how it ended isn't known" (plist-get end :err)))
        (should-not (string-match-p "didn't run" (plist-get end :err)))))))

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
