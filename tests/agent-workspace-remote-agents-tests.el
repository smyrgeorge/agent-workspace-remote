;;; agent-workspace-remote-agents-tests.el --- Tests for Agent workspace remote: a crew's agents on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; Agents whose role has a runs-on:, with their real sessions, on containers:
;; agent-workspace-remote-test-crew.el has the crew, and the agent there.
;; agent-workspace-remote-turns-tests.el has each way a turn starts and ends.

;;; Code:

(defvar agent-shell-openai-codex-acp-command)

(require 'agent-workspace-remote-test-crew)
(require 'agent-workspace-remote-test-jobs)

(ert-deftest agent-workspace-remote-agents/works-there ()
  "It starts there, answers, and its work is here as its turn is over.
Its next turn is on the branch opened here since."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (should (eq (agent-workspace-remote-test-crew--prompt
                   ada "sh: uname -n; pwd; echo two >>one; echo new >new; git add one; git commit -qm Second; echo $AGENT_WORKSPACE_AGENT-$ANTHROPIC_API_KEY-")
                  'done))
      ;; At once: nothing is waited for.
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one new; git log -1 --format=%s; git status --short")
                     "one\ntwo\nnew\nSecond\n?? new"))
      (let ((session (agent-workspace-remote-test-crew--session ada))
            (name (string-trim (agent-workspace-remote-test-crew--there "uname -n"))))
        (should (string-match-p (format "\\[%s /home/builder/\\.cache/.*/files " name) session))
        ;; Who it is, and no key.
        (should (string-search " ada--" session)))
      (agent-workspace-remote-test-crew--here ada "git switch -qc other && echo here >here")
      ;; The crew's command, as it's written here, is the one there.
      (should (eq (agent-workspace-remote-test-crew--prompt
                   ada (format "sh: git branch --show-current; cat here; [ ! -x %s ] || echo found" agent-workspace-command))
                  'done))
      (should (string-search "[other here found ]" (agent-workspace-remote-test-crew--session ada))))))

(ert-deftest agent-workspace-remote-agents/a-turn-of-its-own ()
  "Woken with no prompt, its work is here before that turn is over."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (states nil))
      (should (eq (agent-workspace-remote-test-crew--prompt ada "later: echo later >later") 'done))
      (should (equal (agent-workspace-remote-test-crew--here ada "ls") "one"))
      (agent-workspace-remote-test-crew--there "touch wake")
      (push (agent-workspace-remote-test-crew--in ada 'working) states)
      (push (agent-workspace-remote-test-crew--in ada 'done 'stuck) states)
      (should (equal states '(done working)))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat later") "later")))))

(ert-deftest agent-workspace-remote-agents/not-sent ()
  "The files can't be sent: the agent never gets the prompt, its session says why.
The next prompt is a turn as any."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      ;; A merge under way.
      (agent-workspace-remote-test-crew--here
       ada (concat "git switch -qc theirs; echo theirs >one; git commit -qam Theirs; git switch -qc ours HEAD~;"
                   " echo ours >one; git commit -qam Ours; git merge theirs >/dev/null 2>&1; echo mine >mine"))
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: echo there >there") 'stuck))
      (let ((session (agent-workspace-remote-test-crew--session ada)))
        (should (string-search "couldn't be sent to buildbox, so the agent didn't get this prompt" session))
        ;; Once.
        (should (= (length (split-string session "a merge under way")) 2)))
      (should (equal (agent-workspace-remote-test-crew--there "ls prompts 2>/dev/null; true") ""))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat mine; git status --short one") "mine\nUU one"))
      (agent-workspace-remote-test-crew--here ada "git merge --abort")
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat one mine") 'done))
      (should (string-search "[ours mine ]" (agent-workspace-remote-test-crew--session ada))))))

(ert-deftest agent-workspace-remote-agents/not-back ()
  "The work can't be brought back: its session says why, and none is lost.
Neither what's there, nor what changed here; the next prompt brings it back."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-send ada "sh: echo there >>one; until [ -e ~/go ]; do sleep 0.1; done" :submit t)
      (agent-workspace-remote-test-wait
       (lambda () (string-search "sh: echo" (agent-workspace-remote-test-crew--there "cat prompts 2>/dev/null; true"))) "the prompt")
      (agent-workspace-remote-test-crew--here ada "echo here >>one")
      (agent-workspace-remote-test-crew--there "touch go")
      (should (eq (agent-workspace-remote-test-crew--in ada 'stuck 'done) 'stuck))
      (let ((session (agent-workspace-remote-test-crew--session ada)))
        (should (string-search "its work couldn't be brought back from buildbox" session))
        (should (string-search "changed in" session))
        (should (string-search "Nothing is lost" session)))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one") "one\nhere"))
      ;; Both sides changed still: refused before the turn too, the prompt not given.
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: echo again >again") 'stuck))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one; ls") "one\nhere\none"))
      (agent-workspace-remote-test-crew--here ada "git checkout -q one")
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat one") 'done))
      (should (string-search "[one there ]" (agent-workspace-remote-test-crew--session ada)))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one; ls") "one\nthere\none")))))

(ert-deftest agent-workspace-remote-agents/stopped ()
  "Put to sleep, started again, killed, Emacs quitting: no process of it left there.
The work of a turn cut off is back as its next session starts."
  (agent-workspace-remote-test-crew
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (work (concat "sh: echo $((n = $(cat count 2>/dev/null || echo 0) + 1)) >count;"
                        " setsid sleep 4321 & sleep 4321")))
      (cl-flet ((works (count)
                  (agent-workspace-send ada work :submit t)
                  (agent-workspace-remote-test-wait
                   (lambda ()
                     (and (string-search "sleep 4321" (agent-workspace-remote-test-jobs--left machine "sleep 4321"))
                          (equal count (agent-workspace-remote-test-crew--there
                                        "cat .cache/agent-workspace-remote/clones/*/worktrees/*/files/count 2>/dev/null; true"))))
                   "it works"))
                (none-left ()
                  (agent-workspace-remote-test-jobs--none-left machine "sleep 4321")
                  (agent-workspace-remote-test-jobs--none-left machine "small-agent")))
        (works "1")
        (agent-workspace-sleep ada)
        (none-left)
        (agent-workspace-wake ada)
        (agent-workspace-remote-test-crew--in ada 'desk 'stuck)
        (should (equal (agent-workspace-remote-test-crew--here ada "cat count") "1"))
        (works "2")
        (agent-workspace-restart ada)
        (agent-workspace-remote-test-crew--in ada 'desk 'stuck)
        (should (equal (agent-workspace-remote-test-crew--here ada "cat count") "2"))
        (agent-workspace-remote-test-jobs--none-left machine "sleep 4321")
        (works "3")
        (agent-workspace-kill ada)
        (none-left)
        (agent-workspace-wake ada)
        (agent-workspace-remote-test-crew--in ada 'desk 'stuck)
        (works "4")
        (agent-workspace-close-all)
        (none-left)))))

(ert-deftest agent-workspace-remote-agents/not-trusted ()
  "A machine not trusted is asked about once, for all the agents that wait.
Refused, they're stuck and say so, none run here; one stopped meanwhile
doesn't start.  Trusted, it starts there."
  (agent-workspace-remote-test-crew
    :not-trusted
    (let ((ada (agent-workspace-create :role "builder" :name "ada"))
          (bob (agent-workspace-create :role "builder" :name "bob")))
      (cl-flet ((asked (count)
                  (agent-workspace-remote-test-wait
                   (lambda () (equal count (length (plist-get (car agent-workspace-remote--asked) :waiting)))) "asked")
                  (let ((questions (agent-workspace-questions project)))
                    (should (= (length questions) 1))
                    (should (string-search "Trust the remote machine buildbox" (plist-get (car questions) :text)))
                    (should (string-search "agents" (plist-get (car questions) :text)))
                    (plist-get (car questions) :id))))
        (let ((question (asked 2)))
          (should (equal (mapcar #'agent-workspace-agent-state (list ada bob)) '(waking waking)))
          (agent-workspace-question-answer question "Refuse"))
        (dolist (agent (list ada bob))
          (agent-workspace-remote-test-crew--in agent 'stuck)
          (should (string-search "refused the machine buildbox" (agent-workspace-agent-error agent)))
          (should-not (agent-workspace-live-p agent)))
        (agent-workspace-wake ada)
        (agent-workspace-wake bob)
        (let ((question (asked 2)))
          (agent-workspace-sleep bob)
          (agent-workspace-question-answer question "Trust it"))
        (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'desk))
        (should (eq (agent-workspace-agent-state bob) 'asleep))
        (should-not (agent-workspace-questions project))))))

(ert-deftest agent-workspace-remote-agents/no-machine ()
  "No machine with the label, or none reached: stuck, saying so, none run here."
  (agent-workspace-remote-test-crew
    (cl-flet ((stuck (name why)
                (let ((agent (agent-workspace-create :role "builder" :name name)))
                  (should (eq (agent-workspace-remote-test-crew--in agent 'desk 'stuck) 'stuck))
                  (should (string-match-p why (agent-workspace-agent-error agent)))
                  (should-not (agent-workspace-live-p agent)))))
      (agent-workspace-remote-test-list project '(:buildbox (:host "buildbox" :labels ["light"])))
      (stuck "ada" "no machine of .* has the label heavy")
      (agent-workspace-remote-test-list project '(:far (:host "far.invalid" :labels ["heavy"])))
      (agent-workspace-remote-test-trust project "far")
      (stuck "bob" "no machine with the label heavy can be reached (tried: far)"))))

(ert-deftest agent-workspace-remote-agents/its-program-missing-or-signed-out ()
  "An agent not signed in there says so in its session.  Neither it nor one
whose program isn't there gets a session."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew--there "touch signed-out")
    ;; Stuck, then gone home at once: agent-shell ends a session that can't start.
    (let ((ada (agent-workspace-create :role "builder" :name "ada")))
      (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'stuck 'home) '(stuck home)))
      (should (string-search "isn't signed in on buildbox" (agent-workspace-remote-test-crew--session ada)))
      (agent-workspace-remote-test-crew--there "rm signed-out small-agent")
      (agent-workspace-restart ada)
      (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'stuck 'home) '(stuck home))))))

(ert-deftest agent-workspace-remote-agents/finish ()
  "`finish' there moves the issue here, sent by that agent, its work back first."
  (let ((bd (expand-file-name "tests/stand-in-bd.pl"
                              (file-name-directory (file-truename (locate-library "agent-workspace"))))))
    (skip-unless (and (executable-find "perl") (file-exists-p bd)))
    (agent-workspace-remote-test-crew
      (let* ((bin (make-temp-file "bin" t))
             (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
             (exec-path (cons bin exec-path))
             (issue nil)
             (ada nil)
             (callers nil)
             (caller (symbol-function 'agent-workspace-caller)))
        (write-region (format "#!/bin/sh\nexec perl %s \"$@\"\n" (shell-quote-argument bd)) nil
                      (expand-file-name "bd" bin) nil 'silent)
        (set-file-modes (expand-file-name "bd" bin) #o755)
        (make-directory (expand-file-name ".beads" project))
        (write-region ".beads/\n" nil (expand-file-name ".git/info/exclude" project) t 'silent)
        (cl-flet ((issue ()
                    (car (json-parse-string (agent-workspace-remote-test-machine-call "bd" "show" issue "--json")
                                            :object-type 'plist :array-type 'list))))
          (setq issue (plist-get (json-parse-string
                                  (agent-workspace-remote-test-machine-call
                                   "bd" "create" "--title" "The lexer" "--labels" "build" "--json")
                                  :object-type 'plist)
                                 :id)
                ada (agent-workspace-remote-test-crew--new "ada"))
          (agent-workspace-remote-test-machine-call "bd" "update" issue "--status" "in_progress" "--assignee" "ada")
          (setf (agent-workspace-agent-issue ada) issue)
          (cl-letf (((symbol-function 'agent-workspace-caller)
                     (lambda (pid) (car (push (funcall caller pid) callers)))))
            (should (memq (agent-workspace-remote-test-crew--prompt
                           ada (concat "sh: echo done >done; git add done; git commit -qm Built; agent-workspace finish " issue
                                       " --outcome done --notes 'Built, on the machine.'"))
                          '(done desk))))
          (should (string-search ".ok.:true"
                                 (car (last (split-string (agent-workspace-remote-test-crew--session ada) "end-of-prompt")))))
          (should (equal (agent-workspace-remote-test-crew--here ada "cat done") "done"))
          (should (equal (plist-get (issue) :status) "closed"))
          (should (equal (plist-get (issue) :close_reason) "Built, on the machine."))
          (should (equal (delete-dups (delq nil callers)) (list ada)))
          (should (file-exists-p (expand-file-name ".beads/stand-in.json" project))))))))

;; ====== ON NO MACHINE ======

(ert-deftest agent-workspace-remote-agents/what-it-gets ()
  "A kind's end of a turn, and the variables that go there: never a key."
  (let ((agent-workspace-kinds '((claude :claude-code t) (none :claude-code t :turn-end-meta nil) (own :turn-end-meta its/end)
                                 (codex) (opencode)))
        (denied '("Bash(bd close:*)")))
    (should (equal (mapcar #'agent-workspace-remote--turn-end-key '(claude none own codex))
                   '(_claude/origin nil its/end nil)))
    (cl-letf (((symbol-function 'agent-workspace-session-deny) (lambda (_agent) denied)))
      (cl-flet ((variables (kind)
                  (agent-workspace-remote--agent-variables (agent-workspace--make-agent :name "ada" :kind kind))))
        (should (equal (variables 'codex) '("AGENT_WORKSPACE_AGENT" "BEADS_ACTOR")))
        (should (equal (variables 'opencode) '("AGENT_WORKSPACE_AGENT" "BEADS_ACTOR" "OPENCODE_CONFIG_CONTENT")))
        ;; Without rules it's your own settings, which may have a key.
        (setq denied nil)
        (should (equal (variables 'opencode) '("AGENT_WORKSPACE_AGENT" "BEADS_ACTOR")))))))

(ert-deftest agent-workspace-remote-agents/a-kinds-program ()
  "A kind's program is its command's; one not there, or that fails, has none."
  (let ((agent-workspace-kinds `((codex :config ,(lambda () '((:identifier . codex))))
                                 (absent :config agent-workspace-remote-agents-tests--no-such-function)
                                 (failing :config ,(lambda () (error "No key")))))
        (agent-shell-openai-codex-acp-command '("codex-acp" "--quiet"))
        (inhibit-message t))
    (should (equal (mapcar #'agent-workspace-remote--kind-program '(codex absent failing)) '("codex-acp" nil nil)))
    (with-current-buffer (messages-buffer)
      (should (string-match-p "The configuration of failing can.t be read: No key" (buffer-string)))
      (should-not (string-search "The configuration of absent" (buffer-string))))))

(ert-deftest agent-workspace-remote-agents/an-answer-that-cant-be-read ()
  "What the sending says isn't a place: said, no error."
  (should (string-match-p "can't be read: nonsense"
                          (agent-workspace-remote--agent-carried nil "/w/" "A=1" "nonsense\n"))))

(provide 'agent-workspace-remote-agents-tests)

;;; agent-workspace-remote-agents-tests.el ends here
