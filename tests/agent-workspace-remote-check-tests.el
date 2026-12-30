;;; agent-workspace-remote-check-tests.el --- Tests for Agent workspace remote: check  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote check: what it says of a machine, what the
;; machine lacks, the machines it leaves alone, and its exit status.

;;; Code:

(defvar agent-shell-anthropic-claude-acp-command)
(defvar agent-shell-openai-codex-acp-command)
(defvar agent-shell-opencode-acp-command)

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

(ert-deftest agent-workspace-remote-check/a-machine-ready ()
  "A machine with all it needs: its system, processors and memory; 0."
  (let* ((machine (agent-workspace-remote-test-machine))
         (project (agent-workspace-remote-test-buildbox-project '("ls" "awk")))
         (run (agent-workspace-remote-test-command-on machine project "check")))
    (agent-workspace-remote-test-ends run 0)
    (should (string-match-p (concat "\\`buildbox: ready\n  system      Linux [^\n]+\n  processors  [1-9][0-9]*\n"
                                    "  memory      [0-9]+\\.[0-9] GB\n\\'")
                            (plist-get run :out)))))

(ert-deftest agent-workspace-remote-check/what-is-missing ()
  "A missing rsync and a missing command of `needs' are named: 1.
The check leaves the machine's home folder as it was."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project '("ls" "no-such-command" "g++"))))
      (cl-flet ((home () (agent-workspace-remote-test-machine-exec machine "find" "/home/builder")))
        (let ((before (home)))
          (agent-workspace-remote-test-machine-exec machine "rm" "/usr/bin/rsync")
          (let ((run (agent-workspace-remote-test-command-on machine project "check" "buildbox")))
            (agent-workspace-remote-test-ends run 1)
            (should (string-match-p "\\`buildbox: something is missing\n\\(.*\n\\)+  missing     rsync, no-such-command, g\\+\\+\n\\'"
                                    (plist-get run :out))))
          (should (equal (home) before)))))))

(ert-deftest agent-workspace-remote-check/an-agents-program ()
  "The program of the agents whose role runs on a label of the machine is named.
Not that of a role that runs here, or on another label."
  (let* ((machine (agent-workspace-remote-test-machine))
         (project (agent-workspace-remote-test-buildbox-project))
         (agent-shell-openai-codex-acp-command '("no-codex" "--acp"))
         (agent-shell-opencode-acp-command '("no-opencode" "acp"))
         (agent-shell-anthropic-claude-acp-command '("no-claude")))
    (cl-flet ((role (name kind &optional on)
                (agent-workspace-remote-test-run--write
                 project (format ".agent-workspace/roles/%s.md" name)
                 (format "---\ndescription: x\nkind: %s\n%s---\nWork.\n" kind (if on (format "runs-on: %s\n" on) "")))))
      (role "builder" "codex" "heavy")
      (role "tester" "opencode" "light")
      (role "reviewer" "claude-code")
      (let ((run (agent-workspace-remote-test-command-on machine project "check")))
        (agent-workspace-remote-test-ends run 1)
        (should (string-search "\n  missing     no-codex\n" (plist-get run :out)))))))

(ert-deftest agent-workspace-remote-check/each-machine ()
  "All of the project's machines, only those trusted connected to.
One not checked ends it with 125, or 1 when another lacks something."
  (let* ((machine (agent-workspace-remote-test-machine))
         (project (agent-workspace-remote-test-buildbox-project nil :far '(:host "far.invalid") :new '(:host "buildbox"))))
    (agent-workspace-remote-test-trust project "far")
    (agent-workspace-remote-test-with-crew project
      (let ((run (agent-workspace-remote-test-command-on machine project "check"))
            (before (agent-workspace-remote-test-machine-logins machine)))
        (agent-workspace-remote-test-ends run 125 "not checked: far, new$")
        (should (string-match-p "^buildbox: ready$" (plist-get run :out)))
        (should (string-match-p "^far: can't be reached over SSH\n  .*far\\.invalid" (plist-get run :out)))
        (should (string-match-p "^new: not checked, .*M-x agent-workspace-remote-trust$" (plist-get run :out)))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-command-on machine project "check" "new") 125 "not checked: new$")
        (should (equal (agent-workspace-remote-test-machine-logins machine) before)))
      (should-not (agent-workspace-questions project)))
    (agent-workspace-remote-test-list
     project (concat "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"needs\": [\"no-such-command\"],"
                     "\"machines\": {\"far\": {\"host\": \"far.invalid\"},"
                     "\"buildbox\": {\"host\": \"buildbox\", \"labels\": [\"heavy\"]}}}}}"))
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-command-on machine project "check") 1 "not checked: far$")))

(ert-deftest agent-workspace-remote-check/no-answer ()
  "A machine that takes the connection and says nothing: 125, in time."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project))
          (start (float-time)))
      (agent-workspace-remote-test-machine-docker "pause" (plist-get machine :id))
      (let ((run (agent-workspace-remote-test-command-on machine project "check" "buildbox")))
        (agent-workspace-remote-test-ends run 125 "not checked: buildbox$")
        (should (string-match-p "\\`buildbox: can't be reached over SSH\n" (plist-get run :out))))
      (should (< (- (float-time) start) 20)))))

(ert-deftest agent-workspace-remote-check/a-wrong-use ()
  "No such machine, none listed, wrong `needs', a wrong use: 125, said."
  (let ((project (agent-workspace-remote-test-buildbox-project nil :bad '(:port 1))))
    (cl-flet ((fails (why &rest args)
                (agent-workspace-remote-test-ends
                 (apply #'agent-workspace-remote-test-command nil project "check" args) 125 why)))
      (fails "\"bad\" isn't used: .*\n.*lists no machine farm; it lists buildbox" "farm")
      (fails "one machine, or none" "buildbox" "farm")
      (fails "unknown argument \"--on\"" "--on" "heavy")
      (fails "give it a value" "--project")
      (fails "no such folder" "--project=nowhere")
      (agent-workspace-remote-test-list project "{\"version\": 2, \"agents\": []}")
      (fails "lists no machine in its crew.json")
      (agent-workspace-remote-test-list
       project (concat "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"needs\": \"make\","
                       "\"machines\": {\"buildbox\": {\"host\": \"buildbox\"}}}}}"))
      (fails "needs aren't a list"))))

(provide 'agent-workspace-remote-check-tests)
;;; agent-workspace-remote-check-tests.el ends here
