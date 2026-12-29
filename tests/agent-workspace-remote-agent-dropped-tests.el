;;; agent-workspace-remote-agent-dropped-tests.el --- Tests for Agent workspace remote: an agent's connection drops  -*- lexical-binding: t; -*-

;;; Commentary:

;; A program of bin/agent-workspace-remote agent goes on when the connection
;; drops, and nothing of its input or its output is lost or repeated; the
;; machine stops it if the connection stays lost.  On containers whose network
;; is cut.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-agent)

(ert-deftest agent-workspace-remote-agent-dropped/the-connection-comes-back ()
  "The network cut during an exchange: no line is lost or repeated, either way.
The process here is the same.  Twice, and lines are sent while it's cut."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           ;; It writes while it's cut, too.
           (agent (agent-workspace-remote-test-agent--start
                   machine (concat "(i=0; while [ $i -lt 400 ]; do i=$((i + 1)); echo \"own $i\"; sleep 0.1; done) & "
                                   agent-workspace-remote-test-agent--answers "; wait")))
           (line 0))
      (cl-flet* ((own (prefix) (agent-workspace-remote-test-agent--of agent prefix))
                 (send (count)
                   (dotimes (_ count)
                     (process-send-string agent (format "line %d\n" (cl-incf line)))
                     (accept-process-output nil 0.02))))
        (send 5)
        (agent-workspace-remote-test-wait (lambda () (= (length (own "answer ")) 5)) "No answer")
        (dotimes (time 2)
          (send 20)
          (agent-workspace-remote-test-jobs--network machine "down")
          (send 20)
          (agent-workspace-remote-test-wait
           (lambda () (= (agent-workspace-remote-test-agent--said agent "was lost; trying again for 5 minutes") (1+ time)))
           "The lost connection wasn't seen")
          (send 20)
          (agent-workspace-remote-test-jobs--network machine "up")
          (agent-workspace-remote-test-wait (lambda () (= (length (own "answer ")) line)) "Not all the answers came")
          (should (= (agent-workspace-remote-test-agent--said agent "buildbox: connected again") (1+ time)))
          (should (process-live-p agent)))
        (agent-workspace-remote-test-wait (lambda () (= (length (own "own ")) 400)) "Not all it wrote came")
        (should (equal (own "own ") (agent-workspace-remote-test-agent--numbered "own " 400)))
        (should (equal (own "answer ") (agent-workspace-remote-test-agent--numbered "answer line " line)))
        (process-send-eof agent)
        (should (equal (agent-workspace-remote-test-jobs--lines
                        (plist-get (agent-workspace-remote-test-agent--ends agent 0) :err) "note ")
                       (agent-workspace-remote-test-agent--numbered "note " line)))))))

(ert-deftest agent-workspace-remote-agent-dropped/the-connection-stays-lost ()
  "The network cut for longer than the limit: 125, saying why.
The machine stops the program, with all it started.  One whose connection
comes back too late, its computer asleep meanwhile, says so."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           ;; The machine waits for twice that.
           (process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment))
           (agents (mapcar (lambda (seconds)
                             (agent-workspace-remote-test-agent--start
                              machine (agent-workspace-remote-test-jobs--family seconds)))
                           '(1801 1802))))
      (dolist (agent agents) (agent-workspace-remote-test-run--says agent "started"))
      (cl-flet ((asleep (signal)
                  (agent-workspace-remote-test-machine-call
                   "/bin/kill" (concat "-" signal) "--" (format "-%d" (process-id (cadr agents))))))
        (asleep "STOP")
        (unwind-protect
            (progn
              (agent-workspace-remote-test-jobs--network machine "down")
              (agent-workspace-remote-test-agent--ends
               (car agents) 125 "the connection to buildbox was lost, and didn't come back in 10 seconds")
              (dolist (seconds '(1801 1802))
                (agent-workspace-remote-test-jobs--none-left machine (format "sleep %d" seconds)))
              (agent-workspace-remote-test-jobs--network machine "up"))
          (asleep "CONT")))
      (agent-workspace-remote-test-agent--ends
       (cadr agents) 125 "buildbox stopped the command, as it hadn't heard from here for 20 seconds")
      (agent-workspace-remote-test-jobs--none-left machine "aw-remote-"))))

(ert-deftest agent-workspace-remote-agent-dropped/the-machine-restarted ()
  "The machine restarted meanwhile: 125, as the program is gone."
  (agent-workspace-remote-test-with-machine started
    (let ((agent (agent-workspace-remote-test-agent--start
                  (agent-workspace-remote-test-jobs--quick started) "echo started; sleep 300")))
      (agent-workspace-remote-test-run--says agent "started")
      (agent-workspace-remote-test-machine-restart started)
      (agent-workspace-remote-test-agent--ends
       agent 125 "buildbox: the command is gone, and how it ended isn't known: the machine was started again$"))))

(provide 'agent-workspace-remote-agent-dropped-tests)
;;; agent-workspace-remote-agent-dropped-tests.el ends here
