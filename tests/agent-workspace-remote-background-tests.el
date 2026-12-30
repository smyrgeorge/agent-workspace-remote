;;; agent-workspace-remote-background-tests.el --- Tests for Agent workspace remote: commands left running there  -*- lexical-binding: t; -*-

;;; Commentary:

;; Agents on a machine that leave a command running there as their turn ends,
;; with their real sessions, on containers.  A prompt "left: COMMAND" does
;; (agent-workspace-remote-test-crew.el), and each agent has a helper that's a
;; shell too.  agent-workspace-remote-turns-tests.el has what's counted.

;;; Code:

(require 'agent-workspace-remote-test-crew)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-worktree)

(defconst agent-workspace-remote-background-tests--there
  "cd .cache/agent-workspace-remote/clones/*/worktrees/*/files && "
  "What a script on the machine starts with, to be in the worktree there.")

(ert-deftest agent-workspace-remote-background/waits ()
  "It waits on the command it left, counted, its helper not.
A prompt meanwhile finds the command's changes there.  Once it's over, its
work is here, and the agent at the desk."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-send
       ada (concat "left: until [ -e ~/one ]; do sleep 0.1; done; echo two >>one; echo new >new; touch ~/did;"
                   " until [ -e ~/two ]; do sleep 0.1; done; echo late >late")
       :submit t)
      (agent-workspace-remote-test-crew--in ada 'waiting 'stuck)
      (should (= (agent-workspace-background-commands project) 1))
      (should (= (agent-workspace-remote--commands-elsewhere project) 1))
      (agent-workspace-remote-test-crew--there "touch one; until [ -e did ]; do sleep 0.1; done")
      (agent-workspace-send ada "sh: cat one new; echo turn >turn" :submit t)
      (agent-workspace-remote-test-crew--in ada 'working)
      (should (eq (agent-workspace-remote-test-crew--in ada 'waiting 'stuck) 'waiting))
      (should (string-search "[one two new ]" (agent-workspace-remote-test-crew--session ada)))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one new turn; ls") "one\ntwo\nnew\nturn\nnew\none\nturn"))
      (agent-workspace-remote-test-crew--there "touch two")
      (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'done 'stuck) '(desk done)))
      ;; At once: nothing is waited for.
      (should (equal (agent-workspace-remote-test-crew--here ada "cat late") "late"))
      (should (= (agent-workspace-background-commands project) 0)))))

(ert-deftest agent-workspace-remote-background/connection-lost ()
  "The network cut while it waits: it still waits, and Emacs for nothing.
Back, the command over meanwhile, its work comes."
  (agent-workspace-remote-test-crew
    (let* ((process-environment
            (append (agent-workspace-remote-test-environment
                     (agent-workspace-remote-test-machine-path (agent-workspace-remote-test-jobs--quick machine)))
                    process-environment))
           (ada (agent-workspace-remote-test-crew--new "ada"))
           (states nil)
           (note (lambda (agent _old new) (when (eq agent ada) (push new states)))))
      (agent-workspace-send ada "left: until [ -e ~/go ]; do sleep 0.1; done; echo late >late" :submit t)
      (agent-workspace-remote-test-crew--in ada 'waiting 'stuck)
      (unwind-protect
          (progn
            (add-hook 'agent-workspace-state-change-functions note)
            (agent-workspace-remote-test-jobs--network machine "down")
            (agent-workspace-remote-test-machine-exec machine "touch" "/home/builder/go")
            ;; Longer than a count takes to fail, and the next one to begin.
            (let ((end (+ (float-time) 15)) (longest 0) (last (float-time)))
              (while (< (float-time) end)
                (accept-process-output nil 0.02)
                (setq longest (max longest (- (float-time) last))
                      last (float-time)))
              (should (< longest 1)))
            (should-not states)
            (should (eq (agent-workspace-agent-state ada) 'waiting))
            (should (= (agent-workspace-background-commands project) 1))
            (agent-workspace-remote-test-jobs--network machine "up")
            (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'done 'stuck) '(desk done)))
            (should (equal (agent-workspace-remote-test-crew--here ada "cat late") "late")))
        (remove-hook 'agent-workspace-state-change-functions note)))))

(ert-deftest agent-workspace-remote-background/another-branch-here ()
  "Another branch opened here while a command runs: its work doesn't come.
The session says why, nothing changes on either side, and it comes later."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (branch nil))
      (agent-workspace-send ada "left: until [ -e ~/go ]; do sleep 0.1; done; echo late >late" :submit t)
      (agent-workspace-remote-test-crew--in ada 'waiting 'stuck)
      ;; Named after its first prompt.
      (setq branch (agent-workspace-remote-test-crew--here ada "git branch --show-current"))
      (agent-workspace-remote-test-crew--here ada "git switch -qc other")
      (agent-workspace-remote-test-crew--there "touch go")
      (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'done 'stuck) '(desk done)))
      (agent-workspace-remote-test-wait
       (lambda () (string-search (format "(the branch: other, not %s)" branch) (agent-workspace-remote-test-crew--session ada)))
       (format "why it isn't back: %s" (agent-workspace-remote-test-crew--session ada)))
      (should (equal (agent-workspace-remote-test-crew--here ada "ls; git branch --show-current") "one\nother"))
      (should (equal (agent-workspace-remote-test-crew--there
                      (concat agent-workspace-remote-background-tests--there "cat late; git branch --show-current"))
                     (concat "late\n" branch)))
      (agent-workspace-remote-test-crew--here ada (concat "git switch -q " branch))
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat late") 'done))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat late") "late")))))

(ert-deftest agent-workspace-remote-background/lists ()
  "`background' lists nothing with no agent there, and fails when it can't."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n")))
    (cl-flet ((call (&rest args) (apply #'agent-workspace-remote-test-worktree--call machine dir "background" args)))
      (let ((run (call "--machine" "buildbox")))
        (agent-workspace-remote-test-ends run 0)
        (should (equal (plist-get run :out) "")))
      (agent-workspace-remote-test-ends (call) 125 "on which machine\\?")
      (agent-workspace-remote-test-ends (call "--machine" "other") 125 "lists no machine other"))))

(provide 'agent-workspace-remote-background-tests)
;;; agent-workspace-remote-background-tests.el ends here
