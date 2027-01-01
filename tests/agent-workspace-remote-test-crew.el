;;; agent-workspace-remote-test-crew.el --- For the tests: a crew whose agents run on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; A crew of Agent workspace's with real sessions of `agent-shell', whose
;; builder runs on the machine buildbox: a container (…-test-machine.el),
;; where its program is a small agent, a script for sh that speaks ACP.
;; What a prompt says is what it does:
;;
;;   "sh: COMMAND"     runs COMMAND in its folder, and answers with its output
;;   "later: COMMAND"  answers, then with no prompt, 3 seconds after its home
;;                     has a file wake, runs COMMAND, as an agent woken by a
;;                     command it left running
;;   else              answers "ok"
;;
;; COMMAND has no double quote and no backslash: the script reads no JSON.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-shell)
(require 'agent-shell-mock-agent)
(require 'agent-workspace-parts)
(require 'agent-workspace-remote-agents)
(require 'agent-workspace-remote-trust)

;; As for you: without it no path in a message is turned into the one there.
(agent-workspace-mode 1)

(defconst agent-workspace-remote-test-crew--program "/home/builder/small-agent"
  "The agent's program on the machine: none here has that path.")

(defconst agent-workspace-remote-test-crew--script
  "#!/bin/sh
say() { printf '%s\\n' \"{\\\"jsonrpc\\\":\\\"2.0\\\",$1}\"; }
update() { say \"\\\"method\\\":\\\"session/update\\\",\\\"params\\\":{\\\"sessionId\\\":\\\"s1\\\",\\\"update\\\":{$1}}\"; }
answer() { say \"\\\"id\\\":$id,\\\"result\\\":$1\"; }
chunk() { update \"\\\"sessionUpdate\\\":\\\"agent_message_chunk\\\",\\\"content\\\":{\\\"type\\\":\\\"text\\\",\\\"text\\\":\\\"$1\\\"}\"; }
run() { chunk \"[$(sh -c \"$1\" 2>&1 </dev/null | tr '\\n\\\"\\\\\\\\' ' ..')]\"; }
while IFS= read -r line; do
  id=$(printf '%s\\n' \"$line\" | sed -n 's/.*\"id\":\\([0-9]*\\).*/\\1/p')
  case $line in
    *'\"method\":\"initialize\"'*) answer '{\"protocolVersion\":1,\"agentCapabilities\":{},\"authMethods\":[]}' ;;
    *'\"method\":\"session/new\"'*)
      printf '%s\\n' \"$line\" >>\"$HOME/sessions\"
      if [ -e \"$HOME/signed-out\" ]; then
        say \"\\\"id\\\":$id,\\\"error\\\":{\\\"code\\\":-32000,\\\"message\\\":\\\"Authentication required\\\"}\"
      else
        # A helper, as an MCP server is.
        sh -c 'while :; do sleep 1; done; true' >/dev/null 2>&1 </dev/null &
        answer '{\"sessionId\":\"s1\"}'
      fi ;;
    *'\"method\":\"session/prompt\"'*)
      printf '%s\\n' \"$line\" >>\"$HOME/prompts\"
      command=$(printf '%s\\n' \"$line\" | sed -n 's/.*\"text\":\"\\(sh\\|later\\|left\\): \\([^\"]*\\)\".*/\\1 \\2/p')
      case $command in
        sh*) run \"${command#sh }\"; answer '{\"stopReason\":\"end_turn\"}' ;;
        left*)
          sh -c \"${command#left }; true\" >/dev/null 2>&1 </dev/null &
          answer '{\"stopReason\":\"end_turn\"}' ;;
        later*)
          answer '{\"stopReason\":\"end_turn\"}'
          until [ -e \"$HOME/wake\" ]; do sleep 0.1; done
          # Past the seconds when what it says is still the last turn's.
          sleep 3
          run \"${command#later }\"
          update '\"sessionUpdate\":\"usage_update\",\"used\":1,\"size\":2,\"_meta\":{\"_claude/origin\":{\"kind\":\"task-notification\"}}' ;;
        *) chunk ok; answer '{\"stopReason\":\"end_turn\"}' ;;
      esac ;;
    *) [ -z \"$id\" ] || case $line in *'\"method\"'*) answer '{}' ;; esac ;;
  esac
done
"
  "The agent, a script for sh.")

(defconst agent-workspace-remote-test-crew--seconds 180
  "How long an agent's turn, or its way home, may take at most.
A turn syncs each of its worktrees before and after, with a command of its
own: one with three took over 60 seconds with the whole suite running.
Home once its connection is lost: 13 seconds, then its work is tried to be
brought back 3 times, 2 seconds apart.  Each takes up to 20 to see that the
machine is away: `connect' in bin/agent-workspace-remote.")

(defvar agent-workspace-remote-test-crew--machine nil "The machine, while a test runs.")

(defun agent-workspace-remote-test-crew--install (machine)
  "Put the agent's program on MACHINE."
  (let ((file (make-temp-file "small-agent")))
    (write-region agent-workspace-remote-test-crew--script nil file nil 'silent)
    (set-file-modes file #o755)
    (agent-workspace-remote-test-machine-docker
     "cp" file (concat (plist-get machine :id) ":" agent-workspace-remote-test-crew--program))
    (delete-file file)))

(defun agent-workspace-remote-test-crew--project ()
  "A new project on main, whose builder runs on a machine with the label heavy.
It lists buildbox, which isn't trusted yet."
  (let ((project (agent-workspace-remote-test-project '(:buildbox (:host "buildbox" :labels ["heavy"])))))
    (agent-workspace-remote-test-run--write
     project
     "one" "one\n"
     ".gitignore" ".agent-shell/\n"
     ".agent-workspace/roles/builder.md"
     "---\ndescription: builds\nlabels: build\nkind: small\nruns-on: heavy\n---\nYou build things.\n")
    (dolist (args '(("config" "user.name" "Somebody") ("config" "user.email" "somebody@example.com")
                    ("add" ".") ("commit" "--quiet" "-m" "The crew") ("branch" "-M" "main")))
      (apply #'agent-workspace-remote-test-run--git project args))
    project))

(defmacro agent-workspace-remote-test-crew (&rest body)
  "Run BODY with a crew in `project', its builders on a `machine' of its own.
Its machine is trusted, unless BODY starts with :not-trusted."
  (declare (indent 0) (debug t))
  (let ((not-trusted (eq (car body) :not-trusted)))
    `(agent-workspace-remote-test-with-machine machine
       (agent-workspace-remote-test-crew--install machine)
       (let* ((agent-workspace-remote-test-crew--machine machine)
              (project (agent-workspace-remote-test-crew--project))
              (default-directory project)
              (process-environment
               (append (list "ANTHROPIC_API_KEY=a key")
                       (agent-workspace-remote-test-environment (agent-workspace-remote-test-machine-path machine))))
              (agent-shell-mock-agent-acp-command (list agent-workspace-remote-test-crew--program))
              (agent-workspace-kinds
               '((small :config agent-shell-mock-agent-make-agent-config :claude-code t
                       ;; Its commands are a shell's, as another kind's.
                       :command-regexp nil)))
              (agent-workspace-kind 'small)
              (agent-workspace-loop nil)
              (agent-workspace-remote--trust-file (make-temp-file "trusted")))
         (delete-file agent-workspace-remote--trust-file)
         ,(unless not-trusted '(agent-workspace-remote-test-trust project "buildbox"))
         (unwind-protect (progn ,@(if not-trusted (cdr body) body))
           (agent-workspace-close-all))))))

(defun agent-workspace-remote-test-crew--in (agent &rest states)
  "Wait for AGENT to be in one of STATES, and return that."
  (condition-case nil
      (agent-workspace-remote-test-wait
       (lambda () (car (memq (agent-workspace-agent-state agent) states))) "its state"
       agent-workspace-remote-test-crew--seconds)
    (ert-test-failed
     (ert-fail (list "not in its state" (agent-workspace-agent-state agent) (agent-workspace-agent-error agent)
                     (agent-workspace-remote-test-crew--session agent))))))

(defun agent-workspace-remote-test-crew--new (name)
  "A new builder NAME, once its session is ready."
  (let ((agent (agent-workspace-create :role "builder" :name name)))
    (agent-workspace-remote-test-crew--in agent 'desk 'stuck)
    agent))

(defun agent-workspace-remote-test-crew--session (agent)
  "The text of AGENT's session."
  (let ((buffer (agent-workspace-agent-buffer agent)))
    (if (buffer-live-p buffer)
        (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max)))
      "")))

(defun agent-workspace-remote-test-crew--prompt (agent text)
  "Send AGENT the prompt TEXT; the state it's in once the turn is over."
  (agent-workspace-send agent text :submit t)
  (agent-workspace-remote-test-crew--in agent 'working 'stuck)
  (agent-workspace-remote-test-crew--in agent 'done 'desk 'stuck 'hand))

(defun agent-workspace-remote-test-crew--here (agent script)
  "The output of SCRIPT run by sh in AGENT's worktree here."
  (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" || exit 1\n" script) "sh"
                                            (agent-workspace-agent-worktree agent)))

(defun agent-workspace-remote-test-crew--there (script)
  "The output of SCRIPT run by sh on the machine, as its user."
  (agent-workspace-remote-test-run--on-machine agent-workspace-remote-test-crew--machine script))

;; ====== ITS ROLE'S OTHER REPOSITORIES ======

(defun agent-workspace-remote-test-crew--repository (name)
  "A new repository NAME on main, with the file one, for a role to name."
  (let ((dir (agent-workspace-remote-test-run--repository name "one" (concat name "\n"))))
    (dolist (args '(("config" "user.name" "Somebody") ("config" "user.email" "somebody@example.com")
                    ("branch" "-M" "main")))
      (apply #'agent-workspace-remote-test-run--git dir args))
    dir))

(defun agent-workspace-remote-test-crew--stand-in-bd (project)
  "PROJECT's issues are Agent workspace's stand-in's from now on.
Return the folder to have first in PATH; the test is skipped without it."
  (let ((bd (expand-file-name "tests/stand-in-bd.pl"
                              (file-name-directory (file-truename (locate-library "agent-workspace")))))
        (bin (make-temp-file "bin" t)))
    (unless (and (executable-find "perl") (file-exists-p bd))
      (ert-skip "No perl, or no stand-in bd in Agent workspace's tests"))
    (write-region (format "#!/bin/sh\nexec perl %s \"$@\"\n" (shell-quote-argument bd)) nil
                  (expand-file-name "bd" bin) nil 'silent)
    (set-file-modes (expand-file-name "bd" bin) #o755)
    (make-directory (expand-file-name ".beads" project))
    (write-region ".beads/\n" nil (expand-file-name ".git/info/exclude" project) t 'silent)
    bin))

(defmacro agent-workspace-remote-test-crew-repositories (&rest body)
  "Run BODY, in `agent-workspace-remote-test-crew', its builders with two more
repositories: `ui' for the label ui, and `flow' for flow."
  (declare (indent 0) (debug t))
  `(let* ((bin (agent-workspace-remote-test-crew--stand-in-bd project))
          (ui (agent-workspace-remote-test-crew--repository "ui"))
          (flow (agent-workspace-remote-test-crew--repository "flow"))
          (process-environment (cons (concat "PATH=" bin path-separator (getenv "PATH")) process-environment))
          (exec-path (cons bin exec-path)))
     (agent-workspace-remote-test-run--write
      project ".agent-workspace/roles/builder.md"
      (format "---
description: builds
labels: build
kind: small
runs-on: heavy
repositories:
  - ui: %s
  - flow: %s
deny: Edit(%s{worktree:ui}/kept/**)
---
Yours of ui is {worktree:ui}, and of flow {worktree:flow}.
" (directory-file-name ui) (directory-file-name flow)
              ;; A rule's path is ~/PATH or //PATH: the worktree's own is ~/PATH in
              ;; the home folder, where the tests' folder may be, else /PATH.
              (if (string-prefix-p "~" (abbreviate-file-name project)) "" "/")))
     (agent-workspace-remote-test-run--git project "commit" "--quiet" "-am" "Repositories")
     ,@body))

(defun agent-workspace-remote-test-crew--give (agent labels)
  "Give AGENT a new issue with LABELS, a text; its id, once its turn is over."
  (let ((issue (plist-get (json-parse-string
                           (agent-workspace-remote-test-machine-call
                            "bd" "create" "--title" "The lexer" "--labels" labels "--json")
                           :object-type 'plist)
                          :id)))
    (agent-workspace-give-issue agent issue "The lexer" "task")
    (agent-workspace-remote-test-wait
     (lambda () (string-search (concat "Work on " issue) (agent-workspace-remote-test-crew--there "cat prompts 2>/dev/null; true")))
     "its prompt" agent-workspace-remote-test-crew--seconds)
    (agent-workspace-remote-test-crew--in agent 'done 'desk 'stuck 'hand)
    issue))

(defun agent-workspace-remote-test-crew--in-repository (agent repository script)
  "The output of SCRIPT run by sh in AGENT's worktree here of REPOSITORY, its name."
  (agent-workspace-remote-test-machine-call
   "sh" "-c" (concat "cd \"$1\" || exit 1\n" script) "sh"
   (directory-file-name (agent-workspace-repository-worktree agent repository))))

(defun agent-workspace-remote-test-crew--script (text)
  "Put TEXT in the file do of the machine's home folder, a script for sh.
A prompt of the tests' agent can't have a quote."
  (agent-workspace-remote-test-run--on-machine agent-workspace-remote-test-crew--machine
                                               "printf '%s\\n' \"$1\" >do" text))

(provide 'agent-workspace-remote-test-crew)
;;; agent-workspace-remote-test-crew.el ends here
