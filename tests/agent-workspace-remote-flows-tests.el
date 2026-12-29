;;; agent-workspace-remote-flows-tests.el --- Tests for Agent workspace remote: a flow's commands  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-flows.el: the local command that has a flow's own
;; run on a machine, run by bash as Agent workspace runs it, against the
;; tests' machine.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-flows)

(defun agent-workspace-remote-test-flows--start (machine dir command &optional label variables)
  "Start COMMAND, a flow's, in DIR on MACHINE, with LABEL and VARIABLES.
Its process, for `agent-workspace-remote-test-command-end'."
  (let* ((default-directory dir)
         (process-environment (agent-workspace-remote-test-environment
                               (agent-workspace-remote-test-machine-path machine)))
         (err (make-temp-file "err"))
         (process (progn
                    ;; Not this Emacs's by its environment: the command names it.
                    (setenv "EMACS_SOCKET_NAME" "/nowhere")
                    (make-process
                     :name "flow" :buffer (generate-new-buffer " *flow*")
                     :connection-type 'pipe :noquery t :sentinel #'ignore
                     :command (list "sh" "-c" "exec bash -c \"$1\" 2>\"$0\" </dev/null" err
                                    (funcall agent-workspace-runs-on-function command (or label "heavy")
                                             (agent-workspace-remote-test-run--project) variables))))))
    (process-put process 'err err)
    process))

(defun agent-workspace-remote-test-flows--run (&rest args)
  "How a flow's command ends: `agent-workspace-remote-test-flows--start's ARGS."
  (agent-workspace-remote-test-command-end (apply #'agent-workspace-remote-test-flows--start args)))

(ert-deftest agent-workspace-remote-flows/output-and-status ()
  "A flow's command runs there, by bash, and ends here as it ended there."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
        (machine (agent-workspace-remote-test-machine)))
    (dolist (status '(0 1))
      (should (equal (agent-workspace-remote-test-flows--run
                      machine dir (format "x=(it\\'s); echo \"${x[0]} $(cat a) $(whoami)\"; exit %d" status))
                     (list :status status :out "it's a builder\n" :err ""))))))

(ert-deftest agent-workspace-remote-flows/variables ()
  "The variables named go along as they are; the paths of here don't."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
        (process-environment (append '("BRANCH=feat/a'b $(id) \"c\"" "MAIN=/here" "WORKTREE=/here") process-environment)))
    (setenv "MAIN_BRANCH" nil)
    (should (equal (agent-workspace-remote-test-flows--run
                    (agent-workspace-remote-test-machine) dir
                    "echo \"$BRANCH|${MAIN_BRANCH-none}|${MAIN-none}|${WORKTREE-none}\""
                    nil '("BRANCH" "MAIN_BRANCH"))
                   '(:status 0 :out "feat/a'b $(id) \"c\"|none|none|none\n" :err "")))))

(ert-deftest agent-workspace-remote-flows/cant-be-run-there ()
  "No machine with the label, or one that's stopped: 125, and nothing runs here."
  (agent-workspace-remote-test-with-machine machine
    (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
           (ran (expand-file-name "ran" dir))
           (command (concat "echo ran; touch " (shell-quote-argument ran))))
      (agent-workspace-remote-test-ends
       (agent-workspace-remote-test-flows--run machine dir command "windows") 125 "has the label windows")
      (agent-workspace-remote-test-machine-stop machine)
      (let ((run (agent-workspace-remote-test-flows--run machine dir command)))
        (agent-workspace-remote-test-ends run 125 "buildbox can't be reached")
        (should (equal (plist-get run :out) "")))
      (should-not (file-exists-p ran)))))

(ert-deftest agent-workspace-remote-flows/stopped ()
  "Told to end, the process here is the command: none of its job is left."
  (let* ((machine (agent-workspace-remote-test-machine))
         (run (agent-workspace-remote-test-flows--start
               machine (agent-workspace-remote-test-run--repository "project" "a" "a")
               (agent-workspace-remote-test-jobs--family 1621))))
    (agent-workspace-remote-test-run--says run "started")
    (signal-process run 'SIGTERM)
    (should (equal (plist-get (agent-workspace-remote-test-command-end run) :status) 130))
    (should (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 1621")))))

(ert-deftest agent-workspace-remote-flows/cant-start ()
  "No server, or no command in the package: a user error that says so."
  (let ((server-process nil))
    (should (string-match-p "server-start" (cadr (should-error (agent-workspace-remote--flow-command "true" "heavy" "/" nil)
                                                               :type 'user-error)))))
  (let ((agent-workspace-remote--program "/nowhere/agent-workspace-remote"))
    (should (string-match-p "isn.t there to run"
                            (cadr (should-error (agent-workspace-remote--flow-command "true" "heavy" "/" nil)
                                                :type 'user-error))))))

(provide 'agent-workspace-remote-flows-tests)
;;; agent-workspace-remote-flows-tests.el ends here
