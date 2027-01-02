;;; agent-workspace-remote-request.el --- The shell's questions: bin/agent-workspace-remote  -*- lexical-binding: t; -*-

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

;; bin/agent-workspace-remote asks Emacs which machines a project lists, and
;; whether you trust them: Emacs reads crew.json, and can ask you.
;;
;; It writes its request in a folder of its own (`request': an operation and
;; its arguments, a NUL after each) and has Emacs answer it (emacsclient:
;; `agent-workspace-remote-request') there:
;;
;;   machines PROJECT-DIR LABEL
;;        The project's machines as JSON, those with LABEL if it isn't empty.
;;   machine PROJECT-DIR LABEL [TRIED...]
;;        The first machine with LABEL that isn't one of TRIED, trusted:
;;        its name, its host, its `timeout_minutes' (empty: none), its
;;        `max_jobs' (0: not set, the machine's own limit or 1 then), its
;;        `max_agents' (empty: none), then each path that the
;;        project's `send' names, a line each.  One of TRIED is a name, or
;;        NAME/full: it was reached, and has no place for an agent.
;;   named PROJECT-DIR NAME
;;        The machine NAME, trusted, as `machine' has it.
;;   others PROJECT-DIR LABEL TRIED...
;;        The machines with LABEL that aren't one of TRIED, if any, a line
;;        each: its name, its host, "trusted" or "not-trusted", its `max_jobs'
;;        (0: not set) and its `timeout_minutes'.  It asks you nothing.
;;   check PROJECT-DIR NAME
;;        What to check: the commands the project needs, on a line; then its
;;        machines, or NAME alone if it isn't empty, a line each: its name,
;;        its host, "trusted" or "not-trusted", and the programs that the
;;        project's agents need on it.  It asks you nothing.
;;   copies PROJECT-DIR LABEL
;;        The machines with LABEL, all if it's empty, a line each: its name,
;;        its host, "trusted" or "not-trusted", its `max_jobs' and its
;;        `max_agents' (0: not set).  It asks you nothing.
;;   crew PROJECT-DIR PID FOLDER INPUT COMMAND [ARG...]
;;        What to run for an agent on a machine that asks for COMMAND, if it
;;        may (agent-workspace-remote-crew.el): the program, the folder to
;;        run it in, what's synced for it, "bring", "worktree" or an empty
;;        line, the folder of the agent's worktrees of other repositories,
;;        and the one of them that "worktree" is about, or an empty line.
;;   there PROJECT-DIR PID FILE...
;;        Each FILE, what such a command said, as FILE.there: the agent's
;;        folders in it are those on its machine.
;;   packages PROJECT-DIR
;;        Whose files such an agent reads there too, a line each: a name and
;;        its folder here.
;;
;; `reply' has "ok" on its first line, then that; or "failed", then why.
;; `said' has what to tell whoever runs the command meanwhile.  Not JSON but
;; for `machines': the shell can't read it.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-agents)
(require 'agent-workspace-remote-crew)
(require 'agent-workspace-remote-machines)
(require 'agent-workspace-remote-trust)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-crews "agent-workspace-core")
(declare-function agent-workspace-project "agent-workspace-core")

(defun agent-workspace-remote--write (dir name &rest lines)
  "Write LINES to NAME in DIR, there at once, whole.
Nothing if DIR is gone: its command was stopped."
  (when (file-directory-p dir)
    (let ((coding-system-for-write 'utf-8-unix)
          (part (expand-file-name (concat name ".part") dir)))
      (with-temp-file part
        (dolist (line lines) (insert line "\n")))
      (rename-file part (expand-file-name name dir) t))))

(defun agent-workspace-remote--request-fail (string &rest args)
  "Fail with STRING and ARGS, as `format' has them.
Its quotes as they are, for a terminal, not curved as `user-error' does."
  (user-error "%s" (apply #'format string args)))

(defun agent-workspace-remote--request-project (dir)
  "The project of DIR, its main checkout; a user error if it has none."
  (or (agent-workspace-project dir)
      (agent-workspace-remote--request-fail
       "%s isn't in a git repository's checkout: --project names the one whose machines count" dir)))

(defun agent-workspace-remote--request-machines (project label)
  "PROJECT's machines with LABEL (empty: all) as JSON text."
  (pcase-let ((`(,machines . ,problems) (agent-workspace-remote--machines project)))
    (decode-coding-string
     (json-serialize
      (list :project (directory-file-name project)
            :machines
            (vconcat (mapcar (lambda (machine)
                               (list :name (plist-get machine :name)
                                     :host (plist-get machine :host)
                                     :labels (vconcat (plist-get machine :labels))
                                     :max_jobs (or (plist-get machine :max-jobs) :null)
                                     :max_agents (or (plist-get machine :max-agents) :null)
                                     :timeout_minutes (or (plist-get machine :timeout-minutes) :null)
                                     :trusted (or (agent-workspace-remote--trusted-p project machine) :false)))
                             (agent-workspace-remote--labelled machines label)))
            :problems (vconcat problems)))
     'utf-8)))

(defun agent-workspace-remote--machine-lines (project machines)
  "A line for each of PROJECT's MACHINES: \"buildbox HOST trusted\"."
  (mapcar (lambda (machine)
            (format "%s %s %s" (plist-get machine :name) (plist-get machine :host)
                    (if (agent-workspace-remote--trusted-p project machine) "trusted" "not-trusted")))
          machines))

(defun agent-workspace-remote--request-others (dir project label tried)
  "Answer DIR's request for PROJECT's machines with LABEL, not in TRIED."
  (let ((machines (seq-remove (lambda (machine) (member (plist-get machine :name) tried))
                              (agent-workspace-remote--labelled
                               (car (agent-workspace-remote--machines project)) label))))
    (apply #'agent-workspace-remote--write dir "reply" "ok"
           (cl-mapcar (lambda (line machine)
                        (format "%s %d %s" line (or (plist-get machine :max-jobs) 0)
                                (or (plist-get machine :timeout-minutes) "")))
                      (agent-workspace-remote--machine-lines project machines) machines))
    t))

(defun agent-workspace-remote--request-copies (dir project label)
  "Answer DIR's request for PROJECT's machines with LABEL.
To list the copies or the jobs on them."
  (pcase-let* ((`(,machines . ,problems) (agent-workspace-remote--machines project))
               (labelled (agent-workspace-remote--labelled machines label)))
    (when problems
      (apply #'agent-workspace-remote--write dir "said" problems))
    (unless labelled
      (agent-workspace-remote--request-fail
       "%s" (if (equal label "")
                (format "%s lists no machine in its crew.json (settings.remote.machines)" (directory-file-name project))
              (agent-workspace-remote--no-machine project machines label nil))))
    (apply #'agent-workspace-remote--write dir "reply" "ok"
           (cl-mapcar (lambda (line machine)
                        (format "%s %d %d" line (or (plist-get machine :max-jobs) 0)
                                (or (plist-get machine :max-agents) 0)))
                      (agent-workspace-remote--machine-lines project labelled) labelled))
    t))

(defun agent-workspace-remote--request-check (dir project name)
  "Answer DIR's request for what to check of PROJECT's machine NAME.
NAME empty: of each."
  (pcase-let* ((`(,machines . ,problems) (agent-workspace-remote--machines project))
               (checked (if (equal name "")
                            machines
                          (seq-filter (lambda (machine) (equal (plist-get machine :name) name)) machines))))
    (when problems
      (apply #'agent-workspace-remote--write dir "said" problems))
    (unless machines
      (agent-workspace-remote--request-fail "%s lists no machine in its crew.json (settings.remote.machines)"
                                            (directory-file-name project)))
    (unless checked
      (agent-workspace-remote--request-fail "%s" (agent-workspace-remote--not-listed project machines name)))
    (apply #'agent-workspace-remote--write dir "reply" "ok"
           (string-join (agent-workspace-remote--needs project) " ")
           (cl-mapcar (lambda (line machine)
                        (string-join (cons line (agent-workspace-remote--agent-programs project machine)) " "))
                      (agent-workspace-remote--machine-lines project checked) checked))
    t))

(defun agent-workspace-remote--not-listed (project machines name)
  "That PROJECT's MACHINES have none called NAME, in words."
  (if machines
      (format "%s lists no machine %s; it lists %s" (directory-file-name project) name
              (mapconcat (lambda (machine) (plist-get machine :name)) machines ", "))
    (format "%s lists no machine in its crew.json (settings.remote.machines)" (directory-file-name project))))

(defun agent-workspace-remote--no-machine (project machines label tried)
  "Why none of PROJECT's MACHINES can take a job or an agent for LABEL.
TRIED: those not reached, and as \"NAME/full\" those with no place for an
agent."
  (cond ((seq-some (lambda (name) (string-suffix-p "/full" name)) tried)
         (format "no machine with the label %s has a place for the agent (%s)" label
                 (mapconcat (lambda (name)
                              (if (string-suffix-p "/full" name)
                                  (concat (string-remove-suffix "/full" name) " is full")
                                (concat name " can't be reached")))
                            tried ", ")))
        (tried (format "no machine with the label %s can be reached (tried: %s)" label (string-join tried ", ")))
        (machines (format "no machine of %s has the label %s; it lists %s" (directory-file-name project) label
                          (mapconcat (lambda (machine)
                                       (format "%s (%s)" (plist-get machine :name)
                                               (if-let* ((labels (plist-get machine :labels)))
                                                   (string-join labels ", ")
                                                 "no label")))
                                     machines ", ")))
        (t (format "no machine has the label %s: %s lists none in its crew.json (settings.remote.machines)"
                   label (directory-file-name project)))))

(defun agent-workspace-remote--request-machine (dir project label tried &optional again named)
  "Answer DIR's request for a machine of PROJECT with LABEL, not in TRIED.
NAMED non-nil: for the one of that name, whatever its labels.
Return t, or `later': the reply comes once you've said whether you trust
it.  AGAIN: asked again since you did, what's wrong in the list said
already."
  (pcase-let* ((`(,machines . ,problems) (agent-workspace-remote--machines project))
               (machine (if named
                            (seq-find (lambda (machine) (equal (plist-get machine :name) named)) machines)
                          (seq-find (lambda (machine)
                                      (let ((name (plist-get machine :name)))
                                        (not (or (member name tried) (member (concat name "/full") tried)))))
                                    (agent-workspace-remote--labelled machines label))))
               (name (plist-get machine :name))
               ;; Read first: wrong, it's said before you're asked anything.
               (send (agent-workspace-remote--send project)))
    (unless (or tried again (not problems))
      (apply #'agent-workspace-remote--write dir "said" problems))
    (cond
     ((not machine)
      (agent-workspace-remote--request-fail
       "%s" (if named
                (agent-workspace-remote--not-listed project machines named)
              (agent-workspace-remote--no-machine project machines label tried))))
     ((agent-workspace-remote--trusted-p project machine)
      (apply #'agent-workspace-remote--write dir "reply" "ok" name (plist-get machine :host)
             (format "%s" (or (plist-get machine :timeout-minutes) ""))
             (number-to-string (or (plist-get machine :max-jobs) 0))
             (format "%s" (or (plist-get machine :max-agents) "")) send)
      t)
     ((not (member project (agent-workspace-crews)))
      (agent-workspace-remote--request-fail
       "the machine %s isn't trusted for %s%s, and no crew is open there to ask the user in: M-x agent-workspace-remote-trust in Emacs trusts it"
       name (directory-file-name project)
       (if (agent-workspace-remote--trust-before-p project machine) " as its entry is now" " yet")))
     (t
      (apply #'agent-workspace-remote--write dir "said"
             (append (unless (or tried again) problems)
                     (list (format "waiting for the user's answer in the crew's Activity panel: is the machine %s trusted?"
                                   name))))
      (agent-workspace-remote--trust-ask
       project machine dir
       (lambda (why)
         (agent-workspace-remote--answer
          dir (lambda ()
                (when why (agent-workspace-remote--request-fail "%s" why))
                ;; The list as it is by now.
                (agent-workspace-remote--request-machine dir project label tried t named)))))
      'later))))

(defun agent-workspace-remote--answer (dir function)
  "Call FUNCTION, which answers DIR's request; its error the reply if it fails."
  (condition-case err
      (funcall function)
    (error (agent-workspace-remote--write dir "reply" "failed" (error-message-string err))
           t)))

(defun agent-workspace-remote-request (dir)
  "Answer bin/agent-workspace-remote's request in DIR.
See the top of this file.  Return t, or `later': the reply comes once
you've answered a question."
  (agent-workspace-remote--answer
   dir
   (lambda ()
     (require 'agent-workspace-parts)
     (pcase-let* ((`(,op ,directory ,label . ,tried)
                   (butlast (split-string (with-temp-buffer
                                            (let ((coding-system-for-read 'utf-8-unix))
                                              (insert-file-contents (expand-file-name "request" dir)))
                                            (buffer-string))
                                          "\0")))
                  (project (agent-workspace-remote--request-project directory)))
       (pcase op
         ("machines"
          (agent-workspace-remote--write dir "reply" "ok" (agent-workspace-remote--request-machines project label))
          t)
         ("machine" (agent-workspace-remote--request-machine dir project label tried))
         ("named" (agent-workspace-remote--request-machine dir project nil nil nil label))
         ("others" (agent-workspace-remote--request-others dir project label tried))
         ("check" (agent-workspace-remote--request-check dir project label))
         ("copies" (agent-workspace-remote--request-copies dir project label))
         ("crew"
          (pcase-let ((`(,folder ,input ,command . ,texts) tried))
            (apply #'agent-workspace-remote--write dir "reply" "ok"
                   (agent-workspace-remote--crew-request label folder input command texts)))
          t)
         ("there"
          (agent-workspace-remote--crew-there label tried)
          (agent-workspace-remote--write dir "reply" "ok")
          t)
         ("packages"
          (apply #'agent-workspace-remote--write dir "reply" "ok" (agent-workspace-remote--crew-packages))
          t)
         (_ (agent-workspace-remote--request-fail
             "unknown request %s: Emacs has another version of agent-workspace-remote loaded" op)))))))

(provide 'agent-workspace-remote-request)

;;; agent-workspace-remote-request.el ends here
