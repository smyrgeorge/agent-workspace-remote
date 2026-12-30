;;; agent-workspace-remote-agents.el --- A crew's agents on a machine  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace-remote

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; An agent whose role has a runs-on: works on another machine.  Agent
;; workspace asks `agent-workspace-agent-runs-on-function' for its place
;; there as its session is about to start: here, its worktree is sent to the
;; first machine with that label that has a place for it, `max_agents'
;; (bin/agent-workspace-remote send), and what it works in there is what the
;; answer says.
;;
;; Its program is then run by an Emacs without a window, which syncs its files
;; around each of its turns (agent-workspace-remote-turns.el).
;;
;; Its worktrees of its role's other repositories go along each time, those in
;; `agent-workspace-repositories-directory' by then.  Where each will be there
;; is known as its session starts, before it's made: its session's folders and
;; rules are said once.
;;
;; None of your keys goes there: the agent has what you signed in with on the
;; machine itself.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-flows)
(require 'agent-workspace-remote-readings)
(require 'agent-workspace-remote-work)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-agent-kind "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-name "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-project "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-worktree "agent-workspace-core" (agent) t)
(declare-function agent-workspace-kind-claude-code-p "agent-workspace-core")
(declare-function agent-workspace-agent-buffer "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-state "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agents "agent-workspace-core")
(declare-function agent-workspace-kind-command-regexp "agent-workspace-background")
(declare-function agent-workspace-repositories-directory "agent-workspace-worktree-repositories")
(declare-function agent-workspace-role "agent-workspace-core")
(declare-function agent-workspace-role-kind "agent-workspace-core")
(declare-function agent-workspace-roles "agent-workspace-roles")
(declare-function agent-workspace-session-deny "agent-workspace-session")
(defvar agent-workspace-kinds)
(defvar agent-workspace-quiet-turn)

;; ====== ITS PLACE ======

(defun agent-workspace-remote--agent-place (agent label answer)
  "Prepare AGENT's place on a machine with LABEL, and call ANSWER with it.
For `agent-workspace-agent-runs-on-function', which says what that is, or
with why there's none.  Its worktree is sent, what it left there brought
back first.  Return a function that stops this."
  (let ((server (agent-workspace-remote--flow-server))
        (worktree (or (agent-workspace-agent-worktree agent) (user-error "It has no worktree to send")))
        (project (agent-workspace-agent-project agent)))
    (unless (file-executable-p agent-workspace-remote--program)
      (user-error "%s isn't there to run: install agent-workspace-remote with its bin folder"
                  (abbreviate-file-name agent-workspace-remote--program)))
    (let ((process
           (agent-workspace-remote--call
            project
            (cl-list*
             "env" server
             ;; Whose place it is there, for who finds the machine full.
             (concat "AGENT_WORKSPACE_AGENT=" (agent-workspace-agent-name agent))
             agent-workspace-remote--program "send" "--agent" "--bring" "--on" label
             "--folder" (directory-file-name worktree) "--project" (directory-file-name project)
             "--others" (agent-workspace-remote--others agent)
             (mapcan (lambda (repository)
                       (list "--repository"
                             (directory-file-name (expand-file-name (plist-get repository :path) project))))
                     (plist-get (agent-workspace-role agent) :repositories)))
            (lambda (status out err)
              (funcall answer
                       (if (eql status 0)
                           ;; Not answered, the agent would wait for ever.
                           (condition-case why
                               (agent-workspace-remote--agent-carried agent worktree server out)
                             (error (error-message-string why)))
                         (agent-workspace-remote--not-started agent (agent-workspace-remote--all-said err))))))))
      (lambda ()
        (when (process-live-p process)
          ;; With all it started: it leads a group of its own.
          (signal-process (- (process-id process)) 'TERM))))))

(defun agent-workspace-remote--all-said (err)
  "All that the command said in ERR, its stderr, without its name."
  (let ((said (replace-regexp-in-string "^agent-workspace-remote: " "" (string-trim err))))
    (if (string-empty-p said) "its files couldn't be sent" said)))

(defun agent-workspace-remote--agent-carried (agent worktree server out)
  "AGENT's place, once its WORKTREE was sent, SERVER this Emacs's.
OUT is what `send --agent' said: the machine, and each folder there, the
worktree's first, and where each of its worktrees of other repositories is
or will be.  A string, why not, if it isn't that."
  (let ((machine (and (string-match "^machine \\(.+\\)$" out) (match-string 1 out)))
        (folders (cl-loop for line in (split-string out "\n" t)
                          for (what here there) = (split-string line "\t")
                          when (and (equal what "folder") there) collect (cons here there)
                          when (and (equal what "repository") there)
                          collect (cons (expand-file-name here (agent-workspace-remote--others agent)) there))))
    (if (not (and machine folders))
        (format "what its files' sending said can't be read: %s" (string-trim out))
      (let ((left (agent-workspace-remote--commands-file)))
        (list :command (agent-workspace-remote--turns-command
                        server agent-workspace-remote--program machine worktree (agent-workspace-agent-project agent)
                        (agent-workspace-remote--others agent)
                        (agent-workspace-remote--turn-end-key (agent-workspace-agent-kind agent))
                        ;; Back before Agent workspace says that the turn is over.
                        (/ agent-workspace-quiet-turn 2.0)
                        (agent-workspace-kind-command-regexp (agent-workspace-agent-kind agent))
                        left
                        (agent-workspace-remote--agent-variables agent))
              ;; As this Emacs writes it, not as the command does.
              :folders (cons (cons (directory-file-name worktree) (cdar folders)) (cdr folders))
              :ended (lambda () (agent-workspace-remote--ended agent))
              :background-commands (lambda (count)
                                     (funcall count (agent-workspace-remote--commands-left agent left))))))))

;; How many commands an agent left running there is counted by the Emacs that
;; carries it (agent-workspace-remote-turns.el), which writes it to a file.
;; This one only reads that: it never waits for a machine.

(defvar agent-workspace-remote--commands-dir nil "The folder of those files, or nil: none yet.")
(defvar agent-workspace-remote--commands-files 0 "How many of those files were named.")

(defvar agent-workspace-remote--commands (make-hash-table :test #'eq :weakness 'key)
  "How many commands each agent left on its machine, as last said.
An agent to (SESSION-BUFFER . COUNT): its next session may run here.")

(defun agent-workspace-remote--commands-file ()
  "The name of a new file for how many commands an agent left running."
  (unless agent-workspace-remote--commands-dir
    (setq agent-workspace-remote--commands-dir (make-temp-file "agent-workspace-remote-commands-" t))
    (add-hook 'kill-emacs-hook #'agent-workspace-remote--commands-clear-h))
  (expand-file-name (number-to-string (cl-incf agent-workspace-remote--commands-files))
                    agent-workspace-remote--commands-dir))

(defun agent-workspace-remote--commands-clear-h ()
  "Delete those files, as Emacs exits."
  (ignore-error file-error (delete-directory agent-workspace-remote--commands-dir t)))

(defun agent-workspace-remote--commands-left (agent file)
  "How many commands AGENT left running on its machine, as FILE says.
nil while that isn't known."
  (when-let* ((said (ignore-error file-error
                      (with-temp-buffer (insert-file-contents file) (buffer-string))))
              ((string-match-p "\\`[0-9]+\n\\'" said))
              (count (string-to-number said)))
    (puthash agent (cons (agent-workspace-agent-buffer agent) count) agent-workspace-remote--commands)
    count))

(defun agent-workspace-remote--commands-elsewhere (project)
  "How many of PROJECT's `agent-workspace-background-commands' run on machines."
  (cl-loop for agent in (agent-workspace-agents project)
           for (buffer . count) = (gethash agent agent-workspace-remote--commands)
           when (and buffer (eq buffer (agent-workspace-agent-buffer agent))
                     (eq (agent-workspace-agent-state agent) 'waiting))
           sum count))

(defun agent-workspace-remote--turns-command
    (server program machine worktree project others end-key quiet regexp left variables)
  "The command that carries an agent, its files synced around its turns.
A list, the agent's own command to be added at its end.  PROGRAM runs it
on MACHINE in WORKTREE, of PROJECT, asking the Emacs of SERVER
\(\"EMACS_SOCKET_NAME=FILE\").  OTHERS: the folder of its worktrees of other
repositories.  END-KEY, QUIET, REGEXP, LEFT, the file with
how many commands it left running, and VARIABLES: see
agent-workspace-remote-turns.el."
  ;; Without the trap, an agent that ends as it's written to would end this
  ;; Emacs too, its work not brought back.
  (append (list "env" server "sh" "-c" "trap '' PIPE; exec \"$@\" 6<&0 7>&2 </dev/null" "sh"
                (expand-file-name invocation-name invocation-directory) "-Q" "--batch"
                "--eval" "(setq native-comp-jit-compilation nil load-prefer-newer t)"
                "-l" (locate-library "agent-workspace-remote-turns")
                "-f" "agent-workspace-remote-turns" "--"
                program machine (directory-file-name worktree) (directory-file-name project) others
                (if end-key (symbol-name end-key) "") (number-to-string quiet)
                regexp left)
          variables (list "--")))

(defun agent-workspace-remote--turn-end-key (kind)
  "What a usage update's _meta has as a turn of a KIND of agent ends, or nil."
  (let ((plist (alist-get kind agent-workspace-kinds)))
    (cond ((plist-member plist :turn-end-meta) (plist-get plist :turn-end-meta))
          ((agent-workspace-kind-claude-code-p kind) '_claude/origin))))

(defun agent-workspace-remote--agent-variables (agent)
  "The names of the variables that AGENT's program gets there.
Who it is, no more: another may be a key, or a path of this computer."
  (append '("AGENT_WORKSPACE_AGENT" "BEADS_ACTOR")
          ;; What its role is denied; without that, it's your own settings.
          (when (and (eq (agent-workspace-agent-kind agent) 'opencode) (agent-workspace-session-deny agent))
            '("OPENCODE_CONFIG_CONTENT"))))

;; ====== ITS PROGRAM ======

(defconst agent-workspace-remote--agent-commands
  '((claude-code . agent-shell-anthropic-claude-acp-command)
    (codex . agent-shell-openai-codex-acp-command)
    (opencode . agent-shell-opencode-acp-command)
    (qwen-code . agent-shell-qwen-acp-command)
    (copilot . agent-shell-github-acp-command)
    (goose . agent-shell-goose-acp-command)
    (cursor . agent-shell-cursor-acp-command)
    (mock-agent . agent-shell-mock-agent-acp-command))
  "The variable that has an agent's command, by `agent-shell''s identifier.
Read, as making its client could ask you for a key.")

(defun agent-workspace-remote--agent-programs (project machine)
  "The programs that PROJECT's agents need on MACHINE: (\"git\" \"codex-acp\").
Those of the roles that run on one with a label it has."
  (let ((roles (seq-filter (lambda (role) (member (plist-get (cdr role) :runs-on) (plist-get machine :labels)))
                           (agent-workspace-roles project))))
    (when roles
      (cons "git" (delete-dups (delq nil (mapcar (lambda (role)
                                                   (agent-workspace-remote--kind-program
                                                    (agent-workspace-role-kind (cdr role))))
                                                 roles)))))))

(defun agent-workspace-remote--kind-program (kind)
  "The program that a KIND of agent is, or nil if that isn't known.
\"claude-agent-acp\" for claude-code."
  (when-let* ((config (plist-get (alist-get kind agent-workspace-kinds) :config))
              ;; Its functions that make one aren't autoloaded.
              ((require 'agent-shell nil t))
              ;; An older agent-shell may lack that agent.
              ((functionp config))
              (made (condition-case why
                        (funcall config)
                      (error (message "The configuration of %s can't be read: %s" kind (error-message-string why))
                             nil)))
              (variable (alist-get (alist-get :identifier made) agent-workspace-remote--agent-commands))
              ((boundp variable))
              (program (car-safe (symbol-value variable)))
              ;; One of a list's, in the reply to the shell.
              ((and (stringp program) (not (string-match-p "[[:space:]]" program)))))
    program))

(provide 'agent-workspace-remote-agents)

;;; agent-workspace-remote-agents.el ends here
