;;; agent-workspace-remote-turns.el --- An agent's files synced around its turns  -*- lexical-binding: t; -*-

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

;; A crew's agent on a machine works on its worktree there.  Its files go
;; there before each of its turns, and its work is back here before Emacs
;; learns that the turn is over.  That's done here, in an Emacs of its own
;; without a window, between your Emacs and the agent: your Emacs starts it as
;; the agent's program, it lives as long as the agent, and it never makes
;; yours wait.
;;
;;   sh -c 'trap "" PIPE; exec "$@" 6<&0 7>&2 </dev/null' sh
;;      EMACS -Q --batch -l agent-workspace-remote-turns.el
;;      -f agent-workspace-remote-turns --
;;      PROGRAM MACHINE FOLDER PROJECT OTHERS TURN-END QUIET REGEXP COUNT ENV...
;;      -- COMMAND ARG...
;;
;; PROGRAM is bin/agent-workspace-remote, which runs COMMAND on MACHINE in
;; FOLDER's worktree there (its `agent'), syncs it (`send', `bring') and lists
;; what runs there (`background').  OTHERS is the folder with the agent's
;; worktrees of other repositories: each that's there by then is synced with
;; FOLDER, and one that fails fails them all.  TURN-END, QUIET, REGEXP and COUNT: see
;; `agent-workspace-remote-turns--end-key', `agent-workspace-remote-turns--quiet',
;; `agent-workspace-remote-turns--regexp' and
;; `agent-workspace-remote-turns--file'.  ENV: the variables COMMAND gets.
;; What it reads is on the descriptor 6, as an Emacs without a window reads
;; its own input only a line at a time, everything else waiting; 7 is where
;; errors go.  Without PIPE ignored, an agent that ends as it's written to
;; would end this Emacs too, which doesn't ignore it without a window.
;;
;; The two speak ACP: JSON, a message on each line.  It goes through as it
;; came, but for what's said when a sync fails:
;;
;; - session/prompt, with no other one unanswered: a turn starts.  The files
;;   are sent first, and only then is the message.  They can't be: the agent
;;   never gets it, and it's answered here with why.
;; - A session/prompt while another isn't answered is steered into that turn.
;; - The answer to the last one: the turn is over.  The work is brought back
;;   first.  It can't be: the answer is an error, saying why, and that the
;;   work is still on the machine.  The next prompt brings it back first.
;; - Updates with no prompt unanswered: a turn that the agent started by
;;   itself, over as agent-workspace has it (its core.el): at a usage update
;;   with TURN-END, or once it's been quiet.  Those just after a turn's end
;;   are late ones of that turn.  That counts from when the agent ended it,
;;   not from when its work was back, which may be much later.
;;
;; While a sync runs, what comes from either side waits, in its order.
;;
;; As a turn ends, the commands that the agent left running there are counted
;; (THE COMMANDS IT LEFT RUNNING), and how many is in the file COUNT before
;; your Emacs learns that the turn is over.  While some run, the machine has
;; the files, which they may change: the next prompt goes to the agent with
;; nothing sent before it, but for a worktree in OTHERS that isn't there yet,
;; made since.  They're counted again every few seconds, and once
;; they're over, their work is brought back, and only then does COUNT say so.
;;
;; Who has the files is noted by each sync, in the worktree's git folder, for
;; whoever starts the agent after this one is gone, its connection lost say.
;; What the agent does with no sync before it is noted here: the machine has
;; the files then too (WHO HAS THE FILES).
;;
;; It needs nothing but Emacs: neither agent-workspace nor the rest of this
;; package is loaded in it.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defvar agent-workspace-remote-turns--sync nil
  "A function: the command of \"send\", \"bring\" or \"background\", a list.
Or that of (\"send\" DIR): DIR alone, a worktree of another repository.")

(defvar agent-workspace-remote-turns--machine nil
  "The name of the machine the agent is on.")

(defvar agent-workspace-remote-turns--folder nil
  "The agent's worktree here.")

(defvar agent-workspace-remote-turns--others nil
  "The folder of the agent's worktrees of other repositories.
It may not be there, or have none yet.")

(defvar agent-workspace-remote-turns--end-key nil
  "What a usage update's _meta has at a turn's end, a symbol, or nil: nothing.
For Claude Code `_claude/origin'.")

(defvar agent-workspace-remote-turns--quiet 60
  "The seconds of quiet after which a turn that the agent started is over.
Less than `agent-workspace-quiet-turn', which has your Emacs say so: the
work is back by then.")

(defconst agent-workspace-remote-turns--late 2
  "The seconds after a turn's end when updates are still that turn's.")

(defconst agent-workspace-remote-turns--apart 2.5
  "The seconds from a turn's end, as Emacs got it, to a turn of the agent's own.
More than the 2 in which agent-workspace takes an update for a late one of
the turn before: it wouldn't see that the agent works.")

(defconst agent-workspace-remote-turns--tries 3
  "How often bringing the work back is tried, if it failed for no fixed reason.
The connection was lost, say, or another sync of the folder was under way.")

(defvar agent-workspace-remote-turns--regexp nil
  "What the command line of a command that the agent runs matches.
See `agent-workspace-kind-command-regexp'.")

(defvar agent-workspace-remote-turns--file nil
  "The file that says how many commands the agent left running.
A number, or `unknown'.  Your Emacs reads it.")

(defconst agent-workspace-remote-turns--every '(3 10 30)
  "Seconds until those commands are counted again.
The first after a count that changed, the next after each that didn't, the
last kept: a server left running.  As agent-workspace has it.")

(defvar agent-workspace-remote-turns--commands 0
  "How many commands the agent left running, as last counted.
nil if that couldn't be told as its turn ended.")
(defvar agent-workspace-remote-turns--helpers 'unknown
  "What ran under the agent before its first prompt: (PID . COMMAND-LINE)s.
Its own, and its MCP servers: no command of its.")
(defvar agent-workspace-remote-turns--owed nil
  "How often the work of a turn that's over wasn't brought back, or nil.
As commands still ran, it's tried again later.")
(defvar agent-workspace-remote-turns--look nil "The timer of the next count, or nil.")
(defvar agent-workspace-remote-turns--looking nil "The count that runs outside a turn, or nil: a list of its own.")
(defvar agent-workspace-remote-turns--step 0 "How many counts in a row changed nothing.")
(defvar agent-workspace-remote-turns--agent nil "The process that carries the agent.")
(defvar agent-workspace-remote-turns--deaf nil "Non-nil once the agent couldn't be written to.")
(defvar agent-workspace-remote-turns--from-here nil "What came from Emacs and waits: lines, or `end'.")
(defvar agent-workspace-remote-turns--from-there nil
  "What came from the agent and waits.
Each a cons: when it came, a `float-time', and the line, or `end'.")
(defvar agent-workspace-remote-turns--came nil
  "When what's handled came from the agent, a `float-time', or nil.
Nil for what a timer does, or what came from Emacs.")
(defvar agent-workspace-remote-turns--pumping nil "Non-nil while what waits is handled.")
(defvar agent-workspace-remote-turns--syncing nil
  "The sync that runs, or nil: a plist, its :process, and its :prompt's id.
It has neither while a turn of the agent's own is held back.")
(defvar agent-workspace-remote-turns--prompts nil "The ids of the prompts that aren't answered.")
(defvar agent-workspace-remote-turns--loads nil
  "The ids of the requests for an old session that aren't answered.
The agent tells it again as updates, which are no turn.")
(defvar agent-workspace-remote-turns--own nil "Non-nil in a turn that the agent started by itself.")
(defvar agent-workspace-remote-turns--tools nil "The ids of the tool calls that run in that turn.")
(defvar agent-workspace-remote-turns--timer nil "The timer of that turn's quiet stretch.")
(defvar agent-workspace-remote-turns--session nil "The id of the agent's session, for what's said in it.")
(defvar agent-workspace-remote-turns--over 0
  "When the agent ended the last turn, a `float-time'.")
(defvar agent-workspace-remote-turns--told 0
  "When Emacs was told that the last turn is over, a `float-time'.")

;; ====== LINES ======

(defun agent-workspace-remote-turns--lines (add)
  "A process's filter that calls ADD with each whole line that comes.
Its bytes as they are, without the newline.  A long line comes in many
parts: they're joined once."
  (let ((parts nil))
    (lambda (_process text)
      (let ((from 0) end)
        (while (setq end (string-search "\n" text from))
          (funcall add (apply #'concat (nreverse (cons (substring text from end) parts))))
          (setq parts nil
                from (1+ end)))
        (when (< from (length text))
          (push (substring text from) parts))))))

(defun agent-workspace-remote-turns--read (line)
  "LINE's message, a plist, or nil if it's none."
  (condition-case nil
      (let ((message (json-parse-string (decode-coding-string line 'utf-8) :object-type 'plist
                                        :null-object nil :false-object nil)))
        (and (listp message) message))
    (error nil)))

(defun agent-workspace-remote-turns--text (message)
  "MESSAGE, a plist, as a line without its newline."
  (json-serialize (append '(:jsonrpc "2.0") message)))

(defun agent-workspace-remote-turns--to-emacs (line)
  "Write LINE for your Emacs, at once."
  (send-string-to-terminal (concat line "\n")))

(defun agent-workspace-remote-turns--to-agent (line)
  "Send LINE to the agent, if it still runs.
One that can't be written to is over: it would never answer."
  (when (process-live-p agent-workspace-remote-turns--agent)
    (condition-case why
        (process-send-string agent-workspace-remote-turns--agent (concat line "\n"))
      (error
       (setq agent-workspace-remote-turns--deaf t)
       ;; Its sentinel says that it's over.  Until Emacs 31 that's all: one that
       ;; reads no more counts as ended.  Emacs 32 has it run on.
       (when (process-live-p agent-workspace-remote-turns--agent)
         (message "The agent didn't get a message, and is stopped: %s" (error-message-string why))
         ;; With all that it started: it leads a group of its own.
         (signal-process (- (process-id agent-workspace-remote-turns--agent)) 'TERM))))))

(defun agent-workspace-remote-turns--fail (id why)
  "Answer Emacs's request ID with the error WHY, as JSON-RPC's internal one."
  (agent-workspace-remote-turns--to-emacs
   (agent-workspace-remote-turns--text (list :id id :error (list :code -32603 :message why)))))

;; ====== BOTH WAYS ======

(defun agent-workspace-remote-turns--pump ()
  "Handle what waits, until a sync runs.
What the agent sent first: it may end the turn that a prompt waits for."
  (unless agent-workspace-remote-turns--pumping
    (let ((agent-workspace-remote-turns--pumping t))
      (while (and (not agent-workspace-remote-turns--syncing)
                  (or agent-workspace-remote-turns--from-there agent-workspace-remote-turns--from-here))
        (if agent-workspace-remote-turns--from-there
            (let* ((next (pop agent-workspace-remote-turns--from-there))
                   (agent-workspace-remote-turns--came (car next)))
              (agent-workspace-remote-turns--there (cdr next)))
          (agent-workspace-remote-turns--here (pop agent-workspace-remote-turns--from-here)))))))

(defun agent-workspace-remote-turns--add-here (line)
  "LINE, or `end', came from Emacs."
  (unless (agent-workspace-remote-turns--cancel-p line)
    (setq agent-workspace-remote-turns--from-here
          (nconc agent-workspace-remote-turns--from-here (list line))))
  (agent-workspace-remote-turns--pump))

(defun agent-workspace-remote-turns--add-there (line)
  "LINE, or `end', came from the agent."
  (setq agent-workspace-remote-turns--from-there
        (nconc agent-workspace-remote-turns--from-there (list (cons (float-time) line))))
  (agent-workspace-remote-turns--pump))

(defun agent-workspace-remote-turns--cancel-p (line)
  "Non-nil if LINE cancels the prompt whose files are being sent.
The agent hasn't got that one, so it's cancelled here: the sync is stopped."
  (when-let* ((id (plist-get agent-workspace-remote-turns--syncing :prompt))
              ((stringp line))
              ((equal (plist-get (agent-workspace-remote-turns--read line) :method) "session/cancel"))
              (process (plist-get agent-workspace-remote-turns--syncing :process)))
    (plist-put agent-workspace-remote-turns--syncing :cancelled t)
    (when (process-live-p process)
      ;; With all that it started: it leads a group of its own.
      (signal-process (- (process-id process)) 'TERM))
    id))

(defun agent-workspace-remote-turns--here (line)
  "LINE from Emacs goes to the agent, a turn's first one after the files."
  (let* ((message (and (stringp line) (agent-workspace-remote-turns--read line)))
         (method (plist-get message :method))
         (id (plist-get message :id)))
    (cond
     ((eq line 'end)
      (when (process-live-p agent-workspace-remote-turns--agent)
        (process-send-eof agent-workspace-remote-turns--agent)))
     ((and (equal method "session/prompt") id (not agent-workspace-remote-turns--prompts))
      (agent-workspace-remote-turns--before line id))
     (t
      (when id
        (pcase method
          ("session/prompt" (push id agent-workspace-remote-turns--prompts))
          ((or "session/load" "session/resume") (push id agent-workspace-remote-turns--loads))))
      (agent-workspace-remote-turns--to-agent line)))))

(defun agent-workspace-remote-turns--there (line)
  "LINE from the agent goes to Emacs, a turn's last one after the files."
  (let* ((message (and (stringp line) (agent-workspace-remote-turns--read line)))
         (id (and (not (plist-get message :method)) (plist-get message :id))))
    (when-let* ((error (and id (plist-get message :error)))
                ((equal (plist-get error :code) -32000)))
      ;; ACP's "authentication required".
      (setq line (agent-workspace-remote-turns--sign-in message)))
    (cond
     ((eq line 'end) (agent-workspace-remote-turns--ended))
     ((and id (member id agent-workspace-remote-turns--prompts))
      (setq agent-workspace-remote-turns--prompts (remove id agent-workspace-remote-turns--prompts))
      (if agent-workspace-remote-turns--prompts
          (agent-workspace-remote-turns--to-emacs line)
        (agent-workspace-remote-turns--after
         (lambda (why)
           (if why
               (agent-workspace-remote-turns--fail
                id (concat (when-let* ((said (plist-get (plist-get message :error) :message))) (format "%s\n" said)) why))
             (agent-workspace-remote-turns--to-emacs line))))))
     ((and id (member id agent-workspace-remote-turns--loads))
      (setq agent-workspace-remote-turns--loads (remove id agent-workspace-remote-turns--loads)
            agent-workspace-remote-turns--over agent-workspace-remote-turns--came)
      (agent-workspace-remote-turns--to-emacs line))
     ((and (equal (plist-get message :method) "session/update")
           (not agent-workspace-remote-turns--prompts)
           (not agent-workspace-remote-turns--loads))
      (agent-workspace-remote-turns--update line (plist-get message :params)))
     (t (agent-workspace-remote-turns--to-emacs line)))))

(defun agent-workspace-remote-turns--sign-in (message)
  "The error MESSAGE of an agent that isn't signed in, as a line that says where."
  (let ((error (plist-get message :error)))
    (agent-workspace-remote-turns--text
     (list :id (plist-get message :id)
           :error (list :code (plist-get error :code)
                        :message (format "%s\nThe agent isn't signed in on %s: sign in there once, in a terminal, with its own program."
                                         (or (plist-get error :message) "Authentication required")
                                         agent-workspace-remote-turns--machine))))))

;; ====== WHO HAS THE FILES ======

(defun agent-workspace-remote-turns--notes (folder)
  "The folder where the syncs of FOLDER, a worktree's top, note who has its files.
In its git folder, ending in a slash; nil if FOLDER is no worktree's top."
  (let ((git (expand-file-name ".git" folder)))
    (cond ((file-directory-p git) (expand-file-name "agent-workspace-remote/" git))
          ((file-regular-p git)
           (with-temp-buffer
             (insert-file-contents git)
             (when (looking-at "gitdir: \\(.+\\)$")
               (expand-file-name "agent-workspace-remote/" (expand-file-name (match-string 1) folder))))))))

(defun agent-workspace-remote-turns--there-now ()
  "The machine has the files from now on, newer ones: noted, as a sync does.
Those of each worktree that was sent."
  (mapc #'agent-workspace-remote-turns--there-now-in
        (cons agent-workspace-remote-turns--folder
              (when (and agent-workspace-remote-turns--others (file-directory-p agent-workspace-remote-turns--others))
                (directory-files agent-workspace-remote-turns--others t directory-files-no-dot-files-regexp)))))

(defun agent-workspace-remote-turns--there-now-in (folder)
  "The machine has the files of FOLDER, a worktree, from now on, if it was sent.
See note_sync in bin/agent-workspace-remote."
  (condition-case why
      (when-let* ((notes (agent-workspace-remote-turns--notes folder))
                  (owner (expand-file-name "now/owner" notes))
                  ((file-exists-p owner)))
        (let ((part (concat owner ".part")))
          (write-region (concat agent-workspace-remote-turns--machine "\n") nil part nil 'silent)
          (rename-file part owner t)
          (delete-file (expand-file-name "now/unused" notes))))
    ;; The work is brought back as any: only one that's cut off isn't known of.
    (file-error (message "Who has the agent's files couldn't be noted: %s" (error-message-string why)))))

(defun agent-workspace-remote-turns--not-there ()
  "The agent's worktrees of other repositories that no machine has whole.
Never sent, or the last send of it didn't end: `sending' in its notes."
  (when (and agent-workspace-remote-turns--others (file-directory-p agent-workspace-remote-turns--others))
    (seq-filter
     (lambda (dir)
       (when-let* (((file-regular-p (expand-file-name ".git" dir)))
                   (notes (agent-workspace-remote-turns--notes dir)))
         (or (not (file-exists-p (expand-file-name "now/machine" notes)))
             (file-exists-p (expand-file-name "sending" notes)))))
     (directory-files agent-workspace-remote-turns--others t directory-files-no-dot-files-regexp))))

;; ====== A TURN ======

(defun agent-workspace-remote-turns--before (line id)
  "LINE, the prompt ID, starts a turn: the files sent, then LINE.
What a turn before left there is brought back first (`send --bring').
While commands that the agent left running go on, the files there are the
newer ones: LINE alone, once each worktree that isn't there yet is."
  (agent-workspace-remote-turns--own-over)
  (cond
   ((or (eq agent-workspace-remote-turns--helpers 'unknown) (not agent-workspace-remote-turns--commands))
    (agent-workspace-remote-turns--before-sync
     "background" id "What runs on %s couldn't be listed, so the agent didn't get this prompt:\n%s"
     (lambda (said)
       (let ((listed (agent-workspace-remote-turns--listed said)))
         (when (eq agent-workspace-remote-turns--helpers 'unknown)
           (setq agent-workspace-remote-turns--helpers
                 (mapcar (lambda (process) (cons (car process) (nth 2 process))) (cdr listed))))
         (agent-workspace-remote-turns--counted (agent-workspace-remote-turns--count listed)))
       (agent-workspace-remote-turns--before line id))))
   ((> agent-workspace-remote-turns--commands 0)
    (agent-workspace-remote-turns--before-others (agent-workspace-remote-turns--not-there) line id))
   (t
    (agent-workspace-remote-turns--before-sync
     "send" id "The files couldn't be sent to %s, so the agent didn't get this prompt:\n%s"
     (lambda (_said) (agent-workspace-remote-turns--begin line id))))))

(defun agent-workspace-remote-turns--before-others (dirs line id)
  "Send each of DIRS, worktrees of other repositories, then LINE, the prompt ID."
  (if (not dirs)
      (agent-workspace-remote-turns--begin line id)
    (agent-workspace-remote-turns--before-sync
     (list "send" (car dirs)) id
     (concat (string-replace "%" "%%" (file-name-nondirectory (car dirs)))
             ", the agent's worktree of another repository, couldn't be sent to %s, so the agent didn't get this prompt:\n%s")
     (lambda (_said) (agent-workspace-remote-turns--before-others (cdr dirs) line id)))))

(defun agent-workspace-remote-turns--begin (line id)
  "The agent gets LINE, the prompt ID: its turn begins."
  (agent-workspace-remote-turns--there-now)
  (push id agent-workspace-remote-turns--prompts)
  (agent-workspace-remote-turns--to-agent line))

(defun agent-workspace-remote-turns--before-sync (operation id failed then)
  "Run OPERATION before the prompt ID, and call THEN with what it said.
Cancelled meanwhile, or failed, the prompt is answered here.  FAILED: the
words for that, with the machine and why."
  (agent-workspace-remote-turns--run
   operation
   (lambda (status said)
     (let ((cancelled (plist-get agent-workspace-remote-turns--syncing :cancelled)))
       (setq agent-workspace-remote-turns--syncing nil)
       (cond
        (cancelled
         (agent-workspace-remote-turns--to-emacs
          (agent-workspace-remote-turns--text (list :id id :result '(:stopReason "cancelled")))))
        ((eql status 0) (funcall then said))
        (t (agent-workspace-remote-turns--fail id (format failed agent-workspace-remote-turns--machine said))))))
   id))

(defun agent-workspace-remote-turns--after (then)
  "A turn is over: its work brought back, then THEN called.
With nil, or why the work isn't back.  The commands that it left running
are counted first: one that ends in between may still have changed a file."
  (agent-workspace-remote-turns--own-over)
  (setq agent-workspace-remote-turns--over (or agent-workspace-remote-turns--came (float-time)))
  (agent-workspace-remote-turns--look-over)
  (setq agent-workspace-remote-turns--step 0)
  (if (or (not (process-live-p agent-workspace-remote-turns--agent))
          (eq agent-workspace-remote-turns--helpers 'unknown))
      ;; They're stopped with it; or it never had a prompt.
      (progn (agent-workspace-remote-turns--counted 0)
             (agent-workspace-remote-turns--back then))
    (agent-workspace-remote-turns--run
     "background"
     (lambda (status said)
       (agent-workspace-remote-turns--counted
        (and (eql status 0) (agent-workspace-remote-turns--count (agent-workspace-remote-turns--listed said))))
       (agent-workspace-remote-turns--back then)))))

(defun agent-workspace-remote-turns--back (then &optional tries)
  "Bring the work of a turn that's over back, and call THEN, as `--after' does.
TRIES: how often it was tried."
  (agent-workspace-remote-turns--run
   "bring"
   (lambda (status said)
     (let ((tries (1+ (or tries 0)))
           (left (not (eql agent-workspace-remote-turns--commands 0)))
           ;; 1 is a refusal, which stands until somebody sees to it.
           (may-pass (not (memql status '(0 1)))))
       (if (and may-pass (not left) (< tries agent-workspace-remote-turns--tries))
           (run-at-time 2 nil #'agent-workspace-remote-turns--back then tries)
         (setq agent-workspace-remote-turns--syncing nil
               agent-workspace-remote-turns--told (float-time)
               ;; What still runs there may have changed a file meanwhile.
               agent-workspace-remote-turns--owed (and left may-pass 0))
         (when left
           (agent-workspace-remote-turns--there-now)
           (agent-workspace-remote-turns--look-soon))
         (funcall then
                  (unless (or (eql status 0) agent-workspace-remote-turns--owed)
                    (agent-workspace-remote-turns--not-back "The turn is over, but its work" said))))))))

(defun agent-workspace-remote-turns--not-back (what said)
  "That WHAT couldn't be brought back, as it SAID, for a person."
  (format "%s couldn't be brought back from %s:\n%s\nNothing is lost: it stays there, and your next prompt brings it back first."
          what agent-workspace-remote-turns--machine said))

(defun agent-workspace-remote-turns--run (operation then &optional prompt)
  "Run OPERATION, as `agent-workspace-remote-turns--start' does, for THEN.
Until THEN clears `agent-workspace-remote-turns--syncing', all that comes
waits.  PROMPT: the id of the one it's for, which can be cancelled meanwhile."
  (setq agent-workspace-remote-turns--syncing
        (list :prompt prompt :cancelled nil :process (agent-workspace-remote-turns--start operation then))))

(defun agent-workspace-remote-turns--start (operation then)
  "Run OPERATION, a sync or \"background\", and call THEN once it ended.
As `agent-workspace-remote-turns--sync' takes it.
With its status, and what it said.  Return its process."
  (let ((said (generate-new-buffer " *sync*" t))
        (name (if (consp operation) (car operation) operation))
        (lists (equal operation "background")))
    (make-process
     :name name :buffer said :noquery t :connection-type 'pipe :coding 'utf-8-unix
     ;; What a sync says on stderr, alone.
     :command (append (list "sh" "-c" (format "exec \"$@\" 2>&1 %s </dev/null 6<&-" (if lists "" ">/dev/null")) "sh")
                      (funcall agent-workspace-remote-turns--sync operation))
     :sentinel
     (lambda (process _event)
       (unless (process-live-p process)
         (let ((text (with-current-buffer said (string-trim (buffer-string)))))
           (kill-buffer said)
           (setq text (replace-regexp-in-string "^agent-workspace-remote: " "" text))
           ;; A file left out, say: a notice in the session.  Why it failed is
           ;; said by THEN.
           (when (and (eql (process-exit-status process) 0) (not lists) (not (string-empty-p text)))
             (message "%s" text))
           (funcall then (process-exit-status process)
                    (if (and (string-empty-p text) (not lists)) (format "%s failed" name) text))
           (agent-workspace-remote-turns--pump)))))))

;; ====== THE COMMANDS IT LEFT RUNNING ======

(defun agent-workspace-remote-turns--listed (text)
  "What `background' listed in TEXT: the agents' pids, then the processes.
\(AGENTS (PID PARENT COMMAND-LINE)...), all of them strings."
  (let (agents processes)
    (dolist (line (split-string text "\n" t))
      (cond ((string-match "\\`agent \\([0-9]+\\)\\'" line) (push (match-string 1 line) agents))
            ((string-match "\\`process \\([0-9]+\\) \\([0-9]+\\) \\(.*\\)" line)
             (push (list (match-string 1 line) (match-string 2 line) (match-string 3 line)) processes))))
    (cons agents processes)))

(defun agent-workspace-remote-turns--count (listed)
  "How many commands of the agent's are in LISTED, which `--listed' returned.
As agent-workspace counts one's here: not its helpers, nor what a command
itself started."
  (let ((above (car listed)) (count 0) (case-fold-search nil))
    (while above
      (let (next)
        (pcase-dolist (`(,pid ,parent ,args) (cdr listed))
          (when (member parent above)
            (if (and (string-match-p agent-workspace-remote-turns--regexp args)
                     (not (member (cons pid args) agent-workspace-remote-turns--helpers)))
                (cl-incf count)
              (push pid next))))
        (setq above next)))
    count))

(defun agent-workspace-remote-turns--counted (commands)
  "The agent left COMMANDS running, nil if that's not known: said to your Emacs."
  (setq agent-workspace-remote-turns--step
        (if (equal commands agent-workspace-remote-turns--commands) (1+ agent-workspace-remote-turns--step) 0)
        agent-workspace-remote-turns--commands commands)
  (let ((part (concat agent-workspace-remote-turns--file ".part")))
    (with-file-modes #o700
      ;; A system may empty its temp folder.
      (make-directory (file-name-directory part) t)
      (write-region (format "%s\n" (or commands "unknown")) nil part nil 'silent)
      (rename-file part agent-workspace-remote-turns--file t))))

(defun agent-workspace-remote-turns--look-over ()
  "Count no more until the next turn's end."
  (when agent-workspace-remote-turns--look
    (cancel-timer agent-workspace-remote-turns--look))
  (setq agent-workspace-remote-turns--look nil
        agent-workspace-remote-turns--looking nil))

(defun agent-workspace-remote-turns--look-soon ()
  "Count the commands again in a few seconds."
  (agent-workspace-remote-turns--look-over)
  (setq agent-workspace-remote-turns--look
        (run-at-time (or (nth agent-workspace-remote-turns--step agent-workspace-remote-turns--every)
                         (car (last agent-workspace-remote-turns--every)))
                     nil #'agent-workspace-remote-turns--look-now)))

(defun agent-workspace-remote-turns--look-now ()
  "Count the commands, unless a turn runs: its end does.
What comes meanwhile doesn't wait."
  (cond
   ((or agent-workspace-remote-turns--prompts agent-workspace-remote-turns--own))
   (agent-workspace-remote-turns--syncing (agent-workspace-remote-turns--look-soon))
   (t
    (let ((this (list 'look)))
      (setq agent-workspace-remote-turns--looking this)
      (agent-workspace-remote-turns--start
       "background"
       (lambda (status said)
         ;; A turn may have ended since, which counted them later than this.
         (when (eq this agent-workspace-remote-turns--looking)
           (agent-workspace-remote-turns--looked
            (and (eql status 0) (agent-workspace-remote-turns--count (agent-workspace-remote-turns--listed said)))))))))))

(defun agent-workspace-remote-turns--looked (commands)
  "COMMANDS are left, nil if the machine didn't answer: the last count stays.
None: their work is brought back, and then it's said that they're over."
  (cond
   ((or agent-workspace-remote-turns--prompts agent-workspace-remote-turns--own))
   ((or (not commands) agent-workspace-remote-turns--syncing) (agent-workspace-remote-turns--look-soon))
   (t
    (when (> commands 0) (agent-workspace-remote-turns--counted commands))
    (if (or (zerop commands) agent-workspace-remote-turns--owed)
        (agent-workspace-remote-turns--run
         "bring" (lambda (status said) (agent-workspace-remote-turns--left-back commands status said)))
      (agent-workspace-remote-turns--look-soon)))))

(defun agent-workspace-remote-turns--left-back (commands status said)
  "The work there was brought back with STATUS, COMMANDS still running.
SAID: what the sync said.  No answer waits for it: why it isn't back is a
notice in the session."
  (let ((tries (1+ (or agent-workspace-remote-turns--owed 0))))
    (setq agent-workspace-remote-turns--syncing nil
          ;; Those that failed while commands ran don't count: they're over later.
          agent-workspace-remote-turns--owed (unless (memql status '(0 1)) (if (> commands 0) 0 tries)))
    (if (or (> commands 0)
            (and agent-workspace-remote-turns--owed (< tries agent-workspace-remote-turns--tries)))
        (progn (when (> commands 0) (agent-workspace-remote-turns--there-now))
               (agent-workspace-remote-turns--look-soon))
      (setq agent-workspace-remote-turns--owed nil)
      (unless (eql status 0)
        (message "%s" (agent-workspace-remote-turns--not-back
                       "The commands that the agent left running are over, but their work" said)))
      (agent-workspace-remote-turns--counted 0))))

;; ====== A TURN IT STARTED BY ITSELF ======

(defun agent-workspace-remote-turns--update (line params)
  "LINE, an update with PARAMS, came with no prompt unanswered."
  (let* ((update (plist-get params :update))
         (kind (plist-get update :sessionUpdate))
         (works (and (member kind '("agent_message_chunk" "agent_thought_chunk" "tool_call" "tool_call_update"))
                     (or agent-workspace-remote-turns--own
                         (> (- agent-workspace-remote-turns--came agent-workspace-remote-turns--over)
                            agent-workspace-remote-turns--late))))
         (early (- (+ agent-workspace-remote-turns--told agent-workspace-remote-turns--apart) (float-time))))
    (setq agent-workspace-remote-turns--session (plist-get params :sessionId))
    (cond
     ((and agent-workspace-remote-turns--own (equal kind "usage_update") agent-workspace-remote-turns--end-key
           (plist-get (plist-get update :_meta) agent-workspace-remote-turns--end-key))
      (agent-workspace-remote-turns--own-end line))
     ((and works (not agent-workspace-remote-turns--own) (> early 0))
      (agent-workspace-remote-turns--hold line early))
     (t
      (when works
        (agent-workspace-remote-turns--own-heard update))
      (agent-workspace-remote-turns--to-emacs line)))))

(defun agent-workspace-remote-turns--hold (line seconds)
  "Handle LINE again in SECONDS, all that comes meanwhile waiting behind it."
  (push (cons agent-workspace-remote-turns--came line) agent-workspace-remote-turns--from-there)
  (setq agent-workspace-remote-turns--syncing (list :prompt nil :process nil))
  (run-at-time seconds nil (lambda ()
                             (setq agent-workspace-remote-turns--syncing nil)
                             (agent-workspace-remote-turns--pump))))

(defun agent-workspace-remote-turns--own-heard (update)
  "UPDATE is of a turn that the agent started: its quiet stretch starts again."
  (when-let* ((id (plist-get update :toolCallId))
              (status (or (plist-get update :status)
                          (and (equal (plist-get update :sessionUpdate) "tool_call") "pending"))))
    (setq agent-workspace-remote-turns--tools
          (if (member status '("pending" "in_progress"))
              (cl-adjoin id agent-workspace-remote-turns--tools :test #'equal)
            (remove id agent-workspace-remote-turns--tools))))
  (unless agent-workspace-remote-turns--own
    (agent-workspace-remote-turns--there-now))
  (setq agent-workspace-remote-turns--own t)
  (when agent-workspace-remote-turns--timer
    (cancel-timer agent-workspace-remote-turns--timer))
  (setq agent-workspace-remote-turns--timer
        (unless agent-workspace-remote-turns--tools
          (run-at-time agent-workspace-remote-turns--quiet nil #'agent-workspace-remote-turns--own-end))))

(defun agent-workspace-remote-turns--own-over ()
  "Forget the turn that the agent started: it's over, or a prompt's now."
  (when agent-workspace-remote-turns--timer
    (cancel-timer agent-workspace-remote-turns--timer))
  (setq agent-workspace-remote-turns--own nil
        agent-workspace-remote-turns--tools nil
        agent-workspace-remote-turns--timer nil))

(defun agent-workspace-remote-turns--own-end (&optional line)
  "A turn that the agent started is over: its work back, then LINE, if any.
No answer ends it, which could be an error: why the work isn't back is
said as the agent's own words are."
  (unless agent-workspace-remote-turns--syncing
    (agent-workspace-remote-turns--after
     (lambda (why)
       (when why
         (agent-workspace-remote-turns--to-emacs
          (agent-workspace-remote-turns--text
           (list :method "session/update"
                 :params (list :sessionId agent-workspace-remote-turns--session
                               :update (list :sessionUpdate "agent_message_chunk"
                                             :content (list :type "text" :text (concat "\n\n" why))))))))
       (when line (agent-workspace-remote-turns--to-emacs line))))))

;; ====== THE AGENT'S PROCESS ======

(defun agent-workspace-remote-turns--ended ()
  "The agent's process ended: the work of a turn cut off back, then this ends.
That of the commands it left running too.  With its status."
  (let ((end (lambda (&optional why)
               (when why (message "%s" why))
               (kill-emacs (if agent-workspace-remote-turns--deaf
                               255
                             (process-exit-status agent-workspace-remote-turns--agent))))))
    (if (or agent-workspace-remote-turns--prompts agent-workspace-remote-turns--own
            (not (eql agent-workspace-remote-turns--commands 0)))
        (agent-workspace-remote-turns--after end)
      (funcall end))))

(defun agent-workspace-remote-turns ()
  "Carry an agent, its files synced around each turn, until it ends.
For an Emacs without a window, its arguments as the top of this file has
them."
  (pcase-let* ((args (if (equal (car command-line-args-left) "--") (cdr command-line-args-left) command-line-args-left))
               (`(,program ,machine ,folder ,project ,others ,end-key ,quiet ,regexp ,count . ,rest) args)
               (variables (seq-take-while (lambda (arg) (not (equal arg "--"))) rest))
               (command (nthcdr (1+ (length variables)) rest))
               (where (list "--folder" folder "--project" project)))
    (setq command-line-args-left nil
          agent-workspace-remote-turns--machine machine
          agent-workspace-remote-turns--folder folder
          agent-workspace-remote-turns--others others
          agent-workspace-remote-turns--end-key (unless (string-empty-p end-key) (intern (concat ":" end-key)))
          agent-workspace-remote-turns--quiet (string-to-number quiet)
          agent-workspace-remote-turns--regexp regexp
          agent-workspace-remote-turns--file count
          agent-workspace-remote-turns--sync
          (lambda (operation)
            (pcase operation
              (`(,name ,dir) (list program name "--folder" dir "--project" project "--other" "--machine" machine "--bring"))
              (_ (append (list program operation) where
                         (pcase operation
                           ("send" (list "--others" others "--machine" machine "--bring"))
                           ("bring" (list "--others" others))
                           ("background" (list "--machine" machine)))))))
          agent-workspace-remote-turns--agent
          (make-process
           :name "agent" :noquery t :connection-type 'pipe :coding 'no-conversion
           ;; Its errors go where this one's do.
           :command (append '("sh" "-c" "exec \"$@\" 2>&7 7>&- 6<&-" "sh" ) (list program "agent" "--machine" machine) where
                            (mapcan (lambda (name) (list "--env" name)) variables)
                            (list "--") command)
           :filter (agent-workspace-remote-turns--lines #'agent-workspace-remote-turns--add-there)
           :sentinel (lambda (process _event)
                       (unless (process-live-p process)
                         (agent-workspace-remote-turns--add-there 'end)))))
    (agent-workspace-remote-turns--counted 0)
    (add-hook 'kill-emacs-hook (lambda () (ignore-error file-error (delete-file count))))
    (make-process
     :name "emacs" :noquery t :connection-type 'pipe :coding 'no-conversion
     :command '("sh" "-c" "exec cat <&6 6<&-")
     :filter (agent-workspace-remote-turns--lines #'agent-workspace-remote-turns--add-here)
     :sentinel (lambda (process _event)
                 (unless (process-live-p process)
                   (agent-workspace-remote-turns--add-here 'end))))
    (while t (accept-process-output nil 3600))))

(provide 'agent-workspace-remote-turns)

;;; agent-workspace-remote-turns.el ends here
