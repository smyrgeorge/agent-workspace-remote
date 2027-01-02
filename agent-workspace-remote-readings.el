;;; agent-workspace-remote-readings.el --- What each machine is doing, read while it's looked at  -*- lexical-binding: t; -*-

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

;; The figures of a project's machines and of this computer, for the crew's
;; Machines pane (agent-workspace-remote-pane.el): its processors' use, load,
;; memory, disk, jobs and agents, every 5 seconds while the pane is shown and never
;; else.
;;
;; A process for each of them, `agent-workspace-remote watch', which says
;; them once as it starts, then once for each line it's sent.  So Emacs asks,
;; and goes on: what a machine says comes when it comes.  One that's slow is
;; asked nothing more until it answered; one that doesn't answer is lost, its
;; process ended, and tried again after 5 seconds, then 10, 20 and 30.  A
;; machine you don't trust has no process.
;;
;; A project's rows, this computer's first, are kept with their last 10
;; minutes, for as long as Emacs runs.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-machines)
(require 'agent-workspace-remote-trust)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-pane-changed "agent-workspace-extra-pane")
(declare-function agent-workspace-pane-shown-p "agent-workspace-extra-pane")

(defvar server-name)
(defvar server-process)
(defvar server-socket-dir)
(defvar server-use-tcp)

;; ====== VARIABLES ======

(defconst agent-workspace-remote--every 5
  "Seconds between two readings of a machine.")

(defconst agent-workspace-remote--late 20
  "Seconds a machine may take to answer: past them it's lost.")

(defconst agent-workspace-remote--late-first 45
  "Seconds a machine may take to answer the first time.
Its connection is made then, or found dead and made anew.")

(defconst agent-workspace-remote--kept 600
  "Seconds of a machine's past that are kept.")

(defvar agent-workspace-remote--readings (make-hash-table :test #'equal)
  "What's read for each project: its main checkout to a plist.
:rows, this computer's then each machine's (`agent-workspace-remote--row');
:problems, what's wrong in its list, strings; :timer, while it's read.")

(defun agent-workspace-remote--row (name &optional machine)
  "A new row, NAME's, of what's read of MACHINE (nil: this computer).
A plist, changed in place:

:name, :machine
:trusted   nil: it isn't, and no connection is made
:reading   its last figures (`agent-workspace-remote--reading-line'), nil:
           none yet
:seen      when they came
:history   (TIME CPU MEMORY) each, in %, the latest first
:lost      non-nil: it doesn't answer; :why, what was said of it, or nil
:retry     when it's tried again; :tries, how many times it was, in a row
:asked     when it was asked for the figures to come, nil: it wasn't
:process   the one that says them; :part and :sample, what it's said of them
           so far; :said, its last words"
  (list :name name :machine machine :trusted (not machine) :reading nil :seen nil :history nil
        :lost nil :why nil :retry 0 :tries 0 :asked nil :process nil :part "" :sample nil :said nil))

(defun agent-workspace-remote--set (row &rest values)
  "Set in ROW, a plist, each of VALUES: KEY VALUE KEY VALUE..."
  (cl-loop for (key value) on values by #'cddr do (plist-put row key value)))

;; ====== WHAT A MACHINE SAYS ======

(defun agent-workspace-remote--numbers (text count)
  "The COUNT numbers in TEXT, or nil if it isn't as many: \"48 64\"."
  (let ((words (split-string text " " t)))
    (and (= (length words) count)
         (seq-every-p (lambda (word) (string-match-p "\\`[0-9]+\\(?:\\.[0-9]+\\)?\\'" word)) words)
         (mapcar #'string-to-number words))))

(defun agent-workspace-remote--job-read (text now)
  "The job of TEXT, `watch's line of one after its \"job\", at NOW, or nil.
Or the agent, after \"agent\": its :folder is its project's.
A plist: :state (`runs' or `waits', an agent's `runs' or `starts'),
:since (nil: not known), :id, :command, :computer, :folder and :agent (nil:
a person's).  Another user's, of the machine's, has its :account, and no
word of the others."
  (pcase (split-string text "\t")
    (`(,state ,seconds ,id ,_ "" "" "" ,account)
     (when-let* ((job (and (not (string-empty-p account))
                           (agent-workspace-remote--job-read
                            (string-join (list state seconds id "" "" "" "") "\t") now))))
       (append (list :account account) job)))
    (`(,state ,seconds ,id ,command ,computer ,folder ,agent)
     (when (and (member state '("runs" "waits" "starts")) (string-match-p "\\`[A-Za-z0-9]+\\'" id))
       (list :id id :state (intern state)
             :since (when-let* ((seconds (agent-workspace-remote--numbers seconds 1))) (- now (car seconds)))
             ;; When it came is in it for a person to read.
             :command (replace-regexp-in-string " (from [-0-9: ]+)\\'" "" command)
             :computer computer :folder folder
             :agent (and (not (string-empty-p agent)) agent))))))

(defun agent-workspace-remote--reading-line (reading key text now)
  "READING with what `watch' said of KEY, TEXT, at NOW: another plist.
:system (\"Linux\"), :cores, :cpu (%), :load, :memory (USED TOTAL) and
:disk (USED FREE), in KB, :jobs and :agents; :limits (JOBS AGENTS), the
machine's own, 0 for none; :unlisted, why its jobs and agents aren't
known.  What isn't as it should be is left out: a machine's text is
whoever's runs there."
  (pcase key
    ("system" (plist-put reading :system (truncate-string-to-width text 12)))
    ((or "cores" "cpu" "load")
     (if-let* ((number (car (agent-workspace-remote--numbers text 1))))
         (plist-put reading (intern (concat ":" key)) (if (equal key "cpu") (min number 100) number))
       reading))
    ((or "memory" "disk")
     (let ((numbers (agent-workspace-remote--numbers text 2)))
       (if (and numbers (> (+ (car numbers) (cadr numbers)) 0) (or (equal key "disk") (> (cadr numbers) 0)))
           (plist-put reading (intern (concat ":" key)) numbers)
         reading)))
    ("limits"
     (if-let* ((limits (agent-workspace-remote--numbers text 2))) (plist-put reading :limits limits) reading))
    ("unlisted" (plist-put reading :unlisted text))
    ((or "job" "agent")
     (let ((list (if (equal key "job") :jobs :agents)))
       (if-let* ((job (agent-workspace-remote--job-read text now)))
           (plist-put reading list (append (plist-get reading list) (list job)))
         reading)))
    (_ reading)))

(defun agent-workspace-remote--memory-percent (reading)
  "The memory READING has used, in %, or nil."
  (pcase (plist-get reading :memory)
    (`(,used ,total) (min 100 (round (* 100.0 used) total)))))

(defun agent-workspace-remote--disk-percent (reading)
  "The disk READING has used, in %, as df says it, or nil."
  (pcase (plist-get reading :disk)
    (`(,used ,free) (ceiling (* 100.0 used) (+ used free)))))

(defun agent-workspace-remote--seen (row reading now)
  "ROW's machine said READING at NOW: it's there, its past longer."
  (agent-workspace-remote--set
   row :reading reading :seen now :lost nil :why nil :tries 0 :asked nil
   :history (cons (list now (plist-get reading :cpu) (agent-workspace-remote--memory-percent reading))
                  (seq-take-while (lambda (past) (> (car past) (- now agent-workspace-remote--kept)))
                                  (plist-get row :history)))))

(defun agent-workspace-remote--history-slots (history key now count)
  "HISTORY's KEY (`cpu' or `memory') in COUNT slots, the oldest first.
Each the mean of what was read in its part of the 10 minutes until NOW, nil
if nothing was.  The slots are the clock's, not NOW's: a bar keeps its
height as it moves left."
  (let* ((width (/ agent-workspace-remote--kept (float count)))
         (last (floor now width))
         (slots (make-vector count nil)))
    (pcase-dolist (`(,time ,cpu ,memory) history)
      (when-let* ((value (if (eq key 'cpu) cpu memory))
                  (slot (- count 1 (- last (floor time width))))
                  ((< -1 slot count)))
        (push value (aref slots slot))))
    (mapcar (lambda (values) (and values (/ (apply #'+ values) (float (length values))))) slots)))

;; ====== ITS PROCESS ======

(defun agent-workspace-remote--environment ()
  "The command's environment: this Emacs's server, no agent.
It asks this Emacs for the machine's host, and whether you trust it."
  (append (list "AGENT_WORKSPACE_AGENT")
          (when (and (bound-and-true-p server-process) (not server-use-tcp))
            (list (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))))
          process-environment))

(defun agent-workspace-remote--command (operation project machine &rest args)
  "The command for OPERATION with ARGS, on PROJECT's MACHINE.
A list; MACHINE nil: on this computer."
  (append (list agent-workspace-remote--program operation) args
          (list "--project" (directory-file-name project))
          (when machine (list "--machine" (plist-get machine :name)))))

(defun agent-workspace-remote--call (project command then)
  "Run COMMAND, a list, in PROJECT, and return its process.
THEN is called once it ended, with its status, its output and what it said
on stderr."
  (let* ((default-directory project)
         (process-environment (agent-workspace-remote--environment))
         (out (generate-new-buffer " *agent-workspace-remote*" t))
         (err (generate-new-buffer " *agent-workspace-remote*" t))
         (left 2)
         (process nil)
         (ended (lambda (&rest _)
                  ;; Both: the last of either may come after the other's end.
                  (when (zerop (cl-decf left))
                    (cl-flet ((text (buffer) (with-current-buffer buffer (prog1 (buffer-string) (kill-buffer)))))
                      (let ((out (text out)) (err (text err)))
                        (funcall then (process-exit-status process) out err))))))
         (errors (make-pipe-process :name "agent-workspace-remote stderr" :buffer err :noquery t
                                    :coding 'utf-8-unix :sentinel ended)))
    (setq process (make-process
                   :name "agent-workspace-remote" :command command
                   :connection-type 'pipe :coding 'utf-8-unix :noquery t
                   :buffer out :stderr errors :sentinel ended))
    (process-send-eof process)
    process))

(defun agent-workspace-remote--row-start (project row now)
  "Start the process that says what ROW's machine of PROJECT is doing, at NOW."
  (let ((default-directory project)
        (process-environment (agent-workspace-remote--environment)))
    (agent-workspace-remote--set
     row :asked now :part "" :sample nil :said nil
     :process (make-process
               :name (concat "agent-workspace-remote " (plist-get row :name))
               :command (agent-workspace-remote--command "watch" project (plist-get row :machine))
               :connection-type 'pipe :coding 'utf-8-unix :noquery t
               :filter (lambda (process text) (agent-workspace-remote--row-hears project row process text))
               :sentinel (lambda (process _event) (agent-workspace-remote--row-ended project row process))))))

(defun agent-workspace-remote--row-hears (project row process text)
  "PROCESS, ROW's of PROJECT, said TEXT: the figures it ends kept.
A login shell may say anything before: only the lines that start with the
command's own word are its."
  (when (eq process (plist-get row :process))
    (let* ((lines (split-string (concat (plist-get row :part) text) "\n"))
           (part (car (last lines))))
      ;; A line without an end isn't one of ours.
      (plist-put row :part (if (> (length part) 65536) "" part))
      (dolist (line (butlast lines))
        (agent-workspace-remote--row-line project row process line)))))

(defun agent-workspace-remote--row-line (project row process line)
  "ROW's PROCESS, for PROJECT, said LINE: \"RUN cpu 34\"."
  (let ((case-fold-search nil)
        (run (process-get process :run)))
    (cond
     ((and (not run) (string-match "\\`\\([A-Za-z0-9]+\\) watches\\'" line))
      (process-put process :run (match-string 1 line)))
     ((and run (string-match (concat "\\`" run " \\([a-z]+\\) ?\\(.*\\)\\'") line))
      (let ((key (match-string 1 line))
            (text (match-string 2 line)))
        (pcase key
          ("sample" (plist-put row :sample (list :system nil)))
          ("end" (process-put process :answered t)
           (agent-workspace-remote--seen row (plist-get row :sample) (float-time))
           (agent-workspace-pane-changed project 'machines))
          (_ (when (plist-get row :sample)
               (plist-put row :sample (agent-workspace-remote--reading-line
                                       (plist-get row :sample) key text (float-time))))))))
     ((string-match "\\`agent-workspace-remote: \\(.+\\)\\'" line)
      (plist-put row :said (match-string 1 line))))))

(defun agent-workspace-remote--row-ended (project row process)
  "ROW's PROCESS, for PROJECT, ended without being told to: it's lost."
  (when (and (eq process (plist-get row :process)) (not (process-live-p process)))
    (agent-workspace-remote--row-lost row (plist-get row :said) (float-time))
    (agent-workspace-pane-changed project 'machines)))

(defun agent-workspace-remote--row-lost (row why now)
  "ROW's machine is lost at NOW, WHY what was said of it, or nil.
Tried again in 5 seconds, 10, 20, then every 30."
  (agent-workspace-remote--row-close row)
  (let ((tries (plist-get row :tries)))
    (agent-workspace-remote--set row :lost t :why why :tries (1+ tries)
                                 :retry (+ now (min 30 (* 5 (expt 2 (min tries 3))))))))

(defun agent-workspace-remote--row-close (row)
  "End ROW's process, if it has one, without waiting for it.
It ends by itself, and its connection with it, as its input does.  One that
hasn't in 3 seconds, its machine silent, is stopped, then killed."
  (when-let* ((process (plist-get row :process)))
    (agent-workspace-remote--set row :process nil :asked nil :sample nil)
    (when (process-live-p process)
      (agent-workspace-remote--process-send process nil)
      (run-at-time 3 nil #'agent-workspace-remote--process-stop process 'TERM))))

(defun agent-workspace-remote--process-send (process text)
  "Send TEXT to PROCESS, or its input's end for nil.
Its input may have closed a moment ago: its sentinel says what of it."
  (condition-case nil
      (if text (process-send-string process text) (process-send-eof process))
    ((error file-error) nil)))

(defun agent-workspace-remote--process-stop (process signal)
  "Send SIGNAL to PROCESS and what it started, if it's still there.
After TERM, 3 seconds later, KILL."
  (when (process-live-p process)
    ;; Its group: a signal to it alone would leave its ssh.
    (signal-process (- (process-id process)) signal)
    (when (eq signal 'TERM)
      (run-at-time 3 nil #'agent-workspace-remote--process-stop process 'KILL))))

;; ====== EVERY 5 SECONDS ======

(defun agent-workspace-remote--row-tick (project row now)
  "ROW's machine of PROJECT asked for its figures at NOW, if it can be."
  (let ((process (plist-get row :process))
        (asked (plist-get row :asked)))
    (cond
     ((not (plist-get row :trusted)) (agent-workspace-remote--row-close row))
     ;; Ended, and its sentinel not run yet: lost, not started anew at once.
     ((and process (not (process-live-p process)))
      (agent-workspace-remote--row-ended project row process))
     ((not process)
      (when (>= now (plist-get row :retry))
        (agent-workspace-remote--row-start project row now)))
     ((not asked)
      (plist-put row :asked now)
      (agent-workspace-remote--process-send process "\n"))
     ((> (- now asked) (if (process-get process :answered) agent-workspace-remote--late
                         agent-workspace-remote--late-first))
      (agent-workspace-remote--row-lost row nil now)))))

(defun agent-workspace-remote--rows (project rows)
  "PROJECT's rows as its list is now, ROWS those there were.
\(ROWS . PROBLEMS).  A machine whose entry changed is another one."
  (pcase-let ((`(,machines . ,problems) (agent-workspace-remote--machines project))
              (own (or (car rows) (agent-workspace-remote--row (agent-workspace-remote--own-name)))))
    (let ((now (cons own
                     (mapcar (lambda (machine)
                               (let ((row (or (seq-find (lambda (row) (equal (plist-get row :machine) machine)) (cdr rows))
                                              (agent-workspace-remote--row (plist-get machine :name) machine))))
                                 (plist-put row :trusted (agent-workspace-remote--trusted-p project machine))
                                 row))
                             machines))))
      (dolist (row rows)
        (unless (memq row now)
          (agent-workspace-remote--row-close row)))
      (cons now problems))))

(defun agent-workspace-remote--own-name ()
  "What this computer is called: \"this Mac\"."
  (if (eq system-type 'darwin) "this Mac" "this computer"))

(defun agent-workspace-remote--tick (project)
  "Each of PROJECT's machines asked for its figures, while its pane is shown."
  (if (not (agent-workspace-pane-shown-p project 'machines))
      (agent-workspace-remote--readings-stop project)
    (let ((readings (gethash project agent-workspace-remote--readings))
          (now (float-time)))
      (condition-case err
          (pcase-let ((`(,rows . ,problems) (agent-workspace-remote--rows project (plist-get readings :rows))))
            (agent-workspace-remote--set readings :rows rows :problems problems))
        ;; The list of those you trust can't be read: none is asked then.
        (error (dolist (row (cdr (plist-get readings :rows)))
                 (plist-put row :trusted nil))
               (plist-put readings :problems (list (error-message-string err)))))
      (dolist (row (plist-get readings :rows))
        (agent-workspace-remote--row-tick project row now))
      (agent-workspace-pane-changed project 'machines))))

(defun agent-workspace-remote--readings-start (project)
  "Read PROJECT's machines from now on, until its pane isn't shown."
  (let ((readings (or (gethash project agent-workspace-remote--readings)
                      (puthash project (list :rows nil :problems nil :timer nil) agent-workspace-remote--readings))))
    (unless (plist-get readings :timer)
      ;; At once, whatever was lost as it was last shown.
      (dolist (row (plist-get readings :rows))
        (agent-workspace-remote--set row :retry 0 :tries 0))
      (plist-put readings :timer
                 (run-at-time 0 agent-workspace-remote--every #'agent-workspace-remote--tick project)))))

(defun agent-workspace-remote--readings-stop (project)
  "Read PROJECT's machines no more: their processes ended."
  (when-let* ((readings (gethash project agent-workspace-remote--readings)))
    (when-let* ((timer (plist-get readings :timer)))
      (cancel-timer timer)
      (plist-put readings :timer nil))
    (mapc #'agent-workspace-remote--row-close (plist-get readings :rows))))

(defun agent-workspace-remote--readings-now (project)
  "Read PROJECT's machines now, those lost tried again at once."
  (when-let* ((readings (gethash project agent-workspace-remote--readings)))
    (dolist (row (plist-get readings :rows))
      (plist-put row :retry 0))
    (agent-workspace-remote--tick project)))

(provide 'agent-workspace-remote-readings)

;;; agent-workspace-remote-readings.el ends here
