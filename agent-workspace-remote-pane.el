;;; agent-workspace-remote-pane.el --- The machines' pane on a crew's stage  -*- lexical-binding: t; -*-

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

;; The machines' pane (H, anywhere in the app): this computer, then each
;; machine the project lists, and the jobs and agents on them.  Agent workspace has it
;; on its stage (`agent-workspace-pane-add', agent-workspace-remote.el);
;; what it shows is read while it's shown (agent-workspace-remote-readings.el).
;;
;;   ▾ M machines · 3 up · 6 jobs, 2 waiting · 1 unreachable   ⚠ atlas: disk 94% full
;;
;; Three boxes.  Machines: each its processors' use and its memory as bars of
;; the last 10 minutes with the figures of now, its disk, its jobs of as many
;; as it takes.  In a graphical frame a bar is an image, two lines high;
;; in a terminal a line of blocks.  Narrower than 86 columns, no bars; than
;; 68, a line for each machine.  Jobs: whose, what, where, for how long.
;; Agents: who, on which project, for how long; they have no key, as the crew's
;; own stop them.  Another user's, of a machine that its users share: the account
;; alone, and no key.
;;
;; Its lines are made here, as text: a table of Agent UI's has a line between
;; its columns, and no row of two lines with an image.  Each is as wide as its
;; box, so that nothing wraps.  A job's line has it as a text property, for
;; RET and x.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'svg)
(require 'ansi-color)
(require 'agent-ui-core)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-agents)
(require 'agent-workspace-remote-machines)
(require 'agent-workspace-remote-readings)
(require 'agent-workspace-remote-trust)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-agent "agent-workspace-core")
(declare-function agent-workspace-agent-face "agent-workspace-core")
(declare-function agent-workspace-background-commands "agent-workspace-background")
(declare-function agent-workspace-buffer-agent "agent-workspace-core")
(declare-function agent-workspace-pane-changed "agent-workspace-extra-pane")
(declare-function agent-workspace-pane-open "agent-workspace-extra-pane")
(declare-function agent-workspace-pane-shown-p "agent-workspace-extra-pane")
(declare-function agent-workspace-project "agent-workspace-core")

(defvar server-process)

;; ====== FACES, LIMITS ======

(defface agent-workspace-remote-cpu '((t :inherit agent-ui-accent))
  "A machine's processors' use, its bars in the machines' pane."
  :group 'agent-workspace-remote)

(defface agent-workspace-remote-memory '((t :inherit font-lock-builtin-face))
  "A machine's memory, its bars in the machines' pane."
  :group 'agent-workspace-remote)

(defconst agent-workspace-remote--full 85
  "How full a disk or a memory is, in %, once it's in the warning colour.")

(defconst agent-workspace-remote--bars 30
  "The bars of the last 10 minutes, at most: one for each 20 seconds.")

;; ====== WHAT'S THERE ======

(defvar agent-workspace-remote--counted (make-hash-table :test #'equal)
  "How many machines each project lists, (TIME . COUNT), for its folded bar.")

(defun agent-workspace-remote--count (project)
  "How many machines PROJECT has, this computer one of them.
Its crew.json read every 5 seconds at most: its bar is drawn at each change
of an agent's."
  (let ((counted (gethash project agent-workspace-remote--counted)))
    (if (and counted (< (- (float-time) (car counted)) agent-workspace-remote--every))
        (cdr counted)
      (let ((count (1+ (length (car (agent-workspace-remote--machines project))))))
        (puthash project (cons (float-time) count) agent-workspace-remote--counted)
        count))))

(defun agent-workspace-remote--project-rows (project)
  "PROJECT's rows, this computer's first (`agent-workspace-remote--row')."
  (plist-get (gethash project agent-workspace-remote--readings) :rows))

(defun agent-workspace-remote--up-p (row)
  "Non-nil if ROW's machine answers."
  (and (plist-get row :trusted) (plist-get row :seen) (not (plist-get row :lost))))

(defun agent-workspace-remote--jobs (rows)
  "The jobs on ROWS' machines, those that run before those that wait.
Each a plist as `agent-workspace-remote--job-read' gives it, with :rows, the
rows of the machines it's on: one that waits is in the queue of each that
can take it, and is one job."
  (let (jobs)
    (dolist (row rows)
      (when (agent-workspace-remote--up-p row)
        (dolist (job (plist-get (plist-get row :reading) :jobs))
          (if-let* ((known (seq-find (lambda (known) (equal (plist-get known :id) (plist-get job :id))) jobs)))
              (plist-put known :rows (append (plist-get known :rows) (list row)))
            (push (append (list :rows (list row)) job) jobs)))))
    (seq-sort-by (lambda (job) (if (eq (plist-get job :state) 'runs) 0 1)) #'< (nreverse jobs))))

(defun agent-workspace-remote--agents (rows)
  "The agents on ROWS' machines, each a plist as a job's, with :rows, its row."
  (cl-loop for row in rows
           when (agent-workspace-remote--up-p row)
           append (mapcar (lambda (agent) (append (list :rows (list row)) agent))
                          (plist-get (plist-get row :reading) :agents))))

(defun agent-workspace-remote--tally (jobs)
  "How many of JOBS run and how many wait: (RUN . WAIT)."
  (let ((run (seq-count (lambda (job) (eq (plist-get job :state) 'runs)) jobs)))
    (cons run (- (length jobs) run))))

(defun agent-workspace-remote--full-p (percent)
  "Non-nil if PERCENT of a disk or a memory is nearly all of it."
  (and percent (>= percent agent-workspace-remote--full)))

;; ====== IN WORDS ======

(defun agent-workspace-remote--ago (time now)
  "TIME as long before NOW, and as the clock had it: \"14m ago, 08:41\"."
  (let ((age (max 0 (- now time))))
    (format "%s ago, %s"
            (cond ((< age 60) "<1m")
                  ((< age 3600) (format "%dm" (/ age 60)))
                  ((< age 86400) (format "%dh" (/ age 3600)))
                  (t (format "%dd" (/ age 86400))))
            (format-time-string (if (< age 43200) "%H:%M" "%a %H:%M") time))))

(defun agent-workspace-remote--size (kb)
  "KB kilobytes, free on a disk: \"382 GB\", \"1.2 TB\"."
  (let ((gb (/ kb 1048576.0)))
    (cond ((>= gb 1000) (format "%.1f TB" (/ gb 1024)))
          ((>= gb 10) (format "%d GB" gb))
          (t (format "%.1f GB" gb)))))

(defun agent-workspace-remote--memory-text (reading)
  "READING's memory, used and all of it: \"21/36G\"; empty if not known."
  (pcase (plist-get reading :memory)
    (`(,used ,total)
     (let ((used (/ used 1048576.0)) (total (/ total 1048576.0)))
       (concat (format (if (< total 10) "%.1f" "%.0f") used) (format "/%.0fG" total))))
    (_ "")))

(defun agent-workspace-remote--system-text (reading)
  "READING's system and processors: \"Linux · 32 cores\"."
  (string-join (delq nil (list (pcase (plist-get reading :system) ("Darwin" "macOS") (system system))
                               (when-let* ((cores (plist-get reading :cores)))
                                 (format "%d core%s" cores (if (= cores 1) "" "s")))))
               " · "))

(defun agent-workspace-remote--time-text (job now)
  "How long JOB has run, or waited, at NOW: \"4m 12s\"; \"6m\", waiting."
  (if-let* ((since (plist-get job :since)))
      (let ((seconds (max 0 (- now since))))
        (cond ((eq (plist-get job :state) 'runs) (agent-ui-format-duration seconds))
              ((< seconds 60) "<1m")
              (t (format "%dm" (/ seconds 60)))))
    "?"))

(defun agent-workspace-remote--own-p (computer)
  "Non-nil if COMPUTER is this one's name, its domain or not."
  (equal (car (split-string computer "\\.")) (car (split-string (system-name) "\\."))))

(defun agent-workspace-remote--whose (project job)
  "Whose JOB is, for PROJECT's crew: \"ken\" in its colour, or \"you\".
One of another computer's, its agent's name, or that computer's.
Another user's of the machine, the account."
  (if-let* ((account (plist-get job :account)))
      (propertize account 'help-echo (format "%s, another user of the machine" account))
    (agent-workspace-remote--whose-own project job)))

(defun agent-workspace-remote--whose-own (project job)
  "Whose JOB is, for PROJECT's crew, a job of your own account.
As `agent-workspace-remote--whose' says it."
  (let* ((name (plist-get job :agent))
         (computer (plist-get job :computer))
         (own (agent-workspace-remote--own-p computer))
         (agent (and own name (agent-workspace-agent name project))))
    (cond (agent (propertize name 'face (list :foreground (face-foreground (agent-workspace-agent-face agent) nil t))))
          (own (or name "you"))
          (t (propertize (or name (car (split-string computer "\\.")))
                         'help-echo (format "from the computer %s" computer))))))

(defun agent-workspace-remote--warnings (rows)
  "What ROWS' machines are short of: (\"atlas: disk 94% full\"...)."
  (cl-loop for row in rows
           for reading = (plist-get row :reading)
           when (agent-workspace-remote--up-p row)
           append (cl-loop for (what . percent) in (list (cons "disk" (agent-workspace-remote--disk-percent reading))
                                                         (cons "memory" (agent-workspace-remote--memory-percent reading)))
                           when (agent-workspace-remote--full-p percent)
                           collect (format "%s: %s %d%% full" (plist-get row :name) what percent))))

;; ====== ITS LINE ======

(defun agent-workspace-remote--jobs-count (run wait)
  "RUN jobs that run and WAIT that wait, in words, or nil: \"6 jobs, 2 waiting\"."
  (unless (and (zerop run) (zerop wait))
    (concat (format "%d job%s" run (if (= run 1) "" "s"))
            (unless (zerop wait) (format ", %d waiting" wait)))))

(defun agent-workspace-remote--pane-line (project)
  "The machines' line for PROJECT: (LEFT . RIGHT).
\"3 up · 6 jobs, 2 waiting · 2 agents · 1 unreachable\", and what's nearly full.
Folded, nothing is read: how many machines there are."
  (if-let* (((agent-workspace-pane-shown-p project 'machines))
            (rows (agent-workspace-remote--project-rows project)))
      (pcase-let ((`(,run . ,wait) (agent-workspace-remote--tally (agent-workspace-remote--jobs rows)))
                  (agents (length (agent-workspace-remote--agents rows)))
                  (lost (seq-count (lambda (row) (plist-get row :lost)) rows))
                  (warnings (agent-workspace-remote--warnings rows)))
        (cons (string-join
               (delq nil (list (format "%d up" (seq-count #'agent-workspace-remote--up-p rows))
                               (agent-workspace-remote--jobs-count
                                (+ run (agent-workspace-remote--commands-here project)) wait)
                               (unless (zerop agents) (format "%d agent%s" agents (if (= agents 1) "" "s")))
                               (unless (zerop lost) (format "%d unreachable" lost))))
               " · ")
              (when warnings
                (propertize (concat "⚠ " (string-join warnings " · ")) 'face 'agent-ui-warning))))
    (let ((count (agent-workspace-remote--count project)))
      (list (if (= count 1) (agent-workspace-remote--own-name) (number-to-string count))))))

;; ====== ITS BARS ======

(defun agent-workspace-remote--graphic-p (ctx)
  "Non-nil if images are shown where CTX draws."
  (and (plist-get ctx :graphic) (image-type-available-p 'svg)))

(defun agent-workspace-remote--bars-image (values width face ctx)
  "VALUES (%, nil: none) as bars in FACE's colour, WIDTH columns, two lines.
\(TOP . BOTTOM), a slice of one image each.  None: a small dash."
  (let* ((lh (plist-get ctx :line-height))
         (w (* width (plist-get ctx :char-width)))
         (pitch (/ w (float (length values))))
         (high (- (* 2 lh) 4.0))
         (none (agent-ui-blend (agent-ui-background) (agent-ui-color 'agent-ui-muted) 0.5))
         (colour (agent-ui-color face))
         (svg (svg-create w (* 2 lh))))
    (cl-loop for value in values for x from 0
             for h = (if value (max 2 (* high (/ value 100.0))) 2)
             do (svg-rectangle svg (* x pitch) (- (* 2 lh) 2 h) (max 1 (- pitch (min 2 (* 0.25 pitch)))) h
                               :rx (min 1 (/ h 2.0)) :fill (if value colour none)))
    (let ((image (agent-ui-svg-image svg)))
      (cl-flet ((line (y) (propertize (make-string width ?\s) 'display (list (list 'slice 0 y w lh) image))))
        (cons (line 0) (line lh))))))

(defun agent-workspace-remote--bars-text (values width face)
  "VALUES (%, nil: none) as blocks in FACE, WIDTH columns, a line.
\(TOP . BOTTOM), BOTTOM blank."
  (cons (mapconcat (lambda (value)
                     (if value
                         (propertize (string (aref "▁▂▃▄▅▆▇█" (min 7 (floor value 12.5)))) 'face face)
                       (propertize "_" 'face 'agent-ui-muted)))
                   values "")
        (make-string width ?\s)))

(defun agent-workspace-remote--bars-of (row key width now ctx)
  "ROW's KEY (`cpu' or `memory') of the last 10 minutes until NOW, as bars.
\(TOP . BOTTOM), two lines, WIDTH columns, for CTX.  A lost machine's dimmed."
  (let* ((graphic (agent-workspace-remote--graphic-p ctx))
         (values (agent-workspace-remote--history-slots
                  (plist-get row :history) key now
                  (if graphic (min agent-workspace-remote--bars (* 2 width)) width)))
         (face (cond ((plist-get row :lost) 'agent-ui-muted)
                     ((eq key 'cpu) 'agent-workspace-remote-cpu)
                     (t 'agent-workspace-remote-memory))))
    (if graphic
        (agent-workspace-remote--bars-image values width face ctx)
      (agent-workspace-remote--bars-text values width face))))

(defun agent-workspace-remote--gauge (percent face ctx)
  "PERCENT as 8 columns filled in FACE, for CTX.
\"━━━━━━──\", or a rounded bar in a graphical frame."
  (if (agent-workspace-remote--graphic-p ctx)
      (let* ((lh (plist-get ctx :line-height))
             (w (* 8 (plist-get ctx :char-width)))
             (high (max 4 (round (* 0.4 lh))))
             (round (/ high 2.0))
             (top (/ (- lh high) 2.0))
             (svg (svg-create w lh)))
        (svg-rectangle svg 0 top w high :rx round
                       :fill (agent-ui-blend (agent-ui-background) (agent-ui-color 'agent-ui-muted) 0.5))
        (svg-rectangle svg 0 top (max high (* w (/ (min 100 percent) 100.0))) high :rx round
                       :fill (agent-ui-color face))
        (propertize (make-string 8 ?\s) 'display (agent-ui-svg-image svg)))
    (let ((filled (min 8 (max 0 (round (* 8 percent) 100)))))
      (concat (propertize (make-string filled ?━) 'face face)
              (propertize (make-string (- 8 filled) ?─) 'face 'agent-ui-muted)))))

;; ====== THE MACHINES ======

(defun agent-workspace-remote--line (cells)
  "A line of CELLS, (TEXT WIDTH [GAP]) each: TEXT cut or padded to WIDTH.
GAP: the blanks after it, 2 if it isn't said."
  (string-trim-right
   (mapconcat (pcase-lambda (`(,text ,width ,gap))
                (concat (agent-ui-pad (or text "") width) (make-string (or gap 2) ?\s)))
              cells "")
   " \\'"))

(defun agent-workspace-remote--widths (width)
  "How wide the machines' columns are in WIDTH: a plist, or nil in too few.
:name, :bars (0: no room for them), :cpu, :memory, :disk and :jobs."
  (let* ((fixed (list :name 18 :cpu 5 :memory 9 :disk 15 :jobs 9))
         ;; 2 blanks after each column, 1 between bars and their figure.
         (bars (/ (- width 18 5 9 15 9 8 2) 2)))
    (cond ((>= bars 8) (append (list :bars (min 40 bars)) fixed))
          ((>= width 64) (append (list :bars 0) fixed)))))

(defun agent-workspace-remote--commands-here (project)
  "How many commands PROJECT's agents left running on this computer.
Agent workspace's count has those on machines too."
  (max 0 (- (agent-workspace-background-commands project) (agent-workspace-remote--commands-elsewhere project))))

(defun agent-workspace-remote--most-jobs (row)
  "How many jobs ROW's machine takes at once, nil for this computer.
PROJECT's `max_jobs', or the machine's own limit if that's lower."
  (when-let* ((machine (plist-get row :machine)))
    (let ((limit (car (plist-get (plist-get row :reading) :limits))))
      (agent-workspace-remote--max-jobs machine (and limit (> limit 0) limit)))))

(defun agent-workspace-remote--own-jobs (project row)
  "ROW's jobs, of PROJECT's crew, in two texts: (\"3 of 3\" . \"2 waiting\").
This computer's: the commands its agents left running, and the jobs that
other computers have on it.  \"?\" when they can't be known."
  (pcase-let ((`(,run . ,wait) (agent-workspace-remote--tally (plist-get (plist-get row :reading) :jobs)))
              (most (agent-workspace-remote--most-jobs row))
              (unlisted (plist-get (plist-get row :reading) :unlisted)))
    (cons (cond
           (unlisted (propertize "?" 'face 'agent-ui-warning 'help-echo unlisted))
           (most (format "%d of %d" run most))
           (t (propertize (number-to-string (+ run (agent-workspace-remote--commands-here project)))
                          'help-echo "What the crew's agents left running here, and wait on")))
          (if (zerop wait) "" (propertize (format "%d waiting" wait) 'face 'agent-ui-warning)))))

(defun agent-workspace-remote--percent (percent)
  "PERCENT in bold, in the warning colour once it's nearly all; \"\" for nil."
  (if percent (propertize (format "%d%%" percent) 'face 'bold) ""))

(defun agent-workspace-remote--percent-full (percent)
  "PERCENT of a disk or a memory, in the warning colour once it's nearly all."
  (let ((text (agent-workspace-remote--percent percent)))
    (when (agent-workspace-remote--full-p percent)
      (setq text (propertize text 'face '(bold agent-ui-warning))))
    text))

(defun agent-workspace-remote--row-figures (project row widths now ctx)
  "ROW's two lines, its machine of PROJECT there: its figures, in WIDTHS."
  (let* ((reading (plist-get row :reading))
         (bars (plist-get widths :bars))
         (cpu (and (> bars 0) (agent-workspace-remote--bars-of row 'cpu bars now ctx)))
         (memory (and (> bars 0) (agent-workspace-remote--bars-of row 'memory bars now ctx)))
         (disk (agent-workspace-remote--disk-percent reading))
         (full (agent-workspace-remote--full-p disk))
         (memory-percent (agent-workspace-remote--memory-percent reading))
         (jobs (agent-workspace-remote--own-jobs project row)))
    (cl-flet ((line (name cpu-bars cpu-text memory-bars memory-text disk-text jobs-text)
                (agent-workspace-remote--line
                 (append (list (list name (plist-get widths :name)))
                         (and cpu-bars (list (list cpu-bars bars 1)))
                         (list (list cpu-text (plist-get widths :cpu)))
                         (and memory-bars (list (list memory-bars bars 1)))
                         (list (list memory-text (plist-get widths :memory))
                               (list disk-text (plist-get widths :disk))
                               (list jobs-text (plist-get widths :jobs) 0)))))
              (muted (text) (propertize text 'face 'agent-ui-muted)))
      (list
       (line (propertize (plist-get row :name) 'face 'bold)
             (car cpu) (agent-workspace-remote--percent (plist-get reading :cpu))
             (car memory) (agent-workspace-remote--percent-full memory-percent)
             (if disk
                 (concat (agent-workspace-remote--gauge disk (if full 'agent-ui-warning 'agent-ui-accent) ctx) " "
                         (agent-workspace-remote--percent-full disk))
               "")
             (car jobs))
       (line (muted (agent-workspace-remote--system-text reading))
             (cdr cpu) (muted (if-let* ((load (plist-get reading :load))) (format "%.1f" load) ""))
             (cdr memory)
             (propertize (agent-workspace-remote--memory-text reading)
                         'face (if (agent-workspace-remote--full-p memory-percent) 'agent-ui-warning 'agent-ui-muted))
             (if-let* ((free (cadr (plist-get reading :disk))))
                 (propertize (concat (if full "⚠ " "") (agent-workspace-remote--size free) " free")
                             'face (if full 'agent-ui-warning 'agent-ui-muted))
               "")
             (cdr jobs))))))

(defun agent-workspace-remote--lost-text (row now)
  "What's said of ROW's machine, which doesn't answer, at NOW.
\"✖ unreachable · last seen 14m ago, 08:41\".  Not reached for another
reason than its connection, that."
  (let* ((why (plist-get row :why))
         (other (and why (not (string-match-p "can't be reached\\|the connection to .* was lost" why)))))
    (propertize (if other
                    (concat "✖ " why)
                  (concat "✖ unreachable · "
                          (if (plist-get row :seen)
                              (concat "last seen " (agent-workspace-remote--ago (plist-get row :seen) now))
                            "not seen yet")))
                'face 'agent-ui-error
                'help-echo (or why (format "No answer in %d seconds" agent-workspace-remote--late)))))

(defun agent-workspace-remote--trust-button (project row)
  "The button that trusts ROW's machine for PROJECT, once you say yes."
  (let ((name (plist-get row :name)))
    (agent-ui-button (propertize "[Trust…]" 'face 'agent-ui-accent)
                     (lambda ()
                       (agent-workspace-remote-trust project name)
                       (agent-workspace-remote--readings-now project))
                     (format "RET: trust %s, asked first" name))))

(defun agent-workspace-remote--row-lines (project row widths width now ctx)
  "ROW's lines, its machine of PROJECT, in WIDTHS' columns, WIDTH in all."
  (let ((name (plist-get widths :name))
        (muted (propertize (plist-get row :name) 'face '(bold agent-ui-muted))))
    (cond
     ((not (plist-get row :trusted))
      (list (agent-workspace-remote--line
             (list (list muted name)
                   (list (propertize "not trusted yet, not connected to" 'face 'agent-ui-muted) (- width name 2 2 8))
                   (list (agent-workspace-remote--trust-button project row) 8 0)))))
     ((plist-get row :lost)
      (let* ((bars (plist-get widths :bars))
             (past (and (> bars 0) (agent-workspace-remote--bars-of row 'cpu bars now ctx)))
             (left (- width name 2 (if past (1+ bars) 0))))
        (list (agent-workspace-remote--line
               (append (list (list muted name))
                       (and past (list (list (car past) bars 1)))
                       (list (list (agent-workspace-remote--lost-text row now) left 0))))
              (agent-workspace-remote--line
               (append (list (list (propertize (agent-workspace-remote--system-text (plist-get row :reading))
                                               'face 'agent-ui-muted)
                                   name))
                       (and past (list (list (cdr past) bars 1))))))))
     ((not (plist-get row :seen))
      (list (agent-workspace-remote--line
             (list (list (propertize (plist-get row :name) 'face 'bold) name)
                   (list (propertize (if (plist-get row :machine) "connecting…" "reading…") 'face 'agent-ui-muted)
                         (- width name 2) 0)))))
     (t (agent-workspace-remote--row-figures project row widths now ctx)))))

(defun agent-workspace-remote--row-short (project row width now)
  "ROW's one line, its machine of PROJECT, in a pane too narrow for columns.
\"atlas · cpu 91% · memory 75% · disk 94% · 3 of 3\", cut to WIDTH."
  (let ((reading (plist-get row :reading)))
    (agent-ui-truncate
     (cond
      ((not (plist-get row :trusted))
       (concat (plist-get row :name) " " (agent-workspace-remote--trust-button project row)))
      ((plist-get row :lost) (concat (plist-get row :name) " " (agent-workspace-remote--lost-text row now)))
      ((not (plist-get row :seen)) (concat (plist-get row :name) " …"))
      (t (string-join
          (append (list (propertize (plist-get row :name) 'face 'bold))
                  (cl-loop for (what . percent)
                           in (list (cons "cpu " (agent-workspace-remote--percent (plist-get reading :cpu)))
                                    (cons "memory " (agent-workspace-remote--percent-full
                                                     (agent-workspace-remote--memory-percent reading)))
                                    (cons "disk " (agent-workspace-remote--percent-full
                                                   (agent-workspace-remote--disk-percent reading))))
                           unless (string-empty-p percent) collect (concat what percent))
                  (list (car (agent-workspace-remote--own-jobs project row))))
          " · ")))
     width)))

(defun agent-workspace-remote--rule (width)
  "The line under a box's header, WIDTH columns."
  (propertize (make-string width ?─) 'face 'agent-ui-muted))

(defun agent-workspace-remote--machines-lines (project rows width now ctx)
  "The lines of the machines' box, ROWS PROJECT's, WIDTH columns, at NOW."
  (if-let* ((widths (agent-workspace-remote--widths width)))
      (let ((bars (plist-get widths :bars)))
        (append
         (list (propertize
                (agent-workspace-remote--line
                 (list (list "Machine" (plist-get widths :name))
                       ;; Over the bars and their figure, where there are bars.
                       (list (if (zerop bars) "CPU" "CPU · load")
                             (+ (plist-get widths :cpu) (if (zerop bars) 0 (1+ bars))))
                       (list "Memory" (+ (plist-get widths :memory) (if (zerop bars) 0 (1+ bars))))
                       (list "Disk" (plist-get widths :disk))
                       (list "Jobs" (plist-get widths :jobs) 0)))
                'face 'bold)
               (agent-workspace-remote--rule width))
         (cdr (cl-loop for row in rows
                       append (cons "" (agent-workspace-remote--row-lines project row widths width now ctx))))))
    (mapcar (lambda (row) (agent-workspace-remote--row-short project row width now)) rows)))

;; ====== THE JOBS ======

(defun agent-workspace-remote--cancelling-p (project job)
  "Non-nil if you cancelled JOB, of PROJECT's machines, a moment ago."
  (when-let* ((time (cdr (assoc (plist-get job :id)
                                (plist-get (gethash project agent-workspace-remote--readings) :cancelled)))))
    (< (- (float-time) time) 60)))

(defun agent-workspace-remote--state-text (project job)
  "The state of JOB, PROJECT's, in words and in its face.
\"▶ running\", \"⧗ waiting: 3 of 3 run\"."
  (let* ((row (car (plist-get job :rows)))
         (run (car (agent-workspace-remote--tally (plist-get (plist-get row :reading) :jobs))))
         (most (agent-workspace-remote--most-jobs row)))
    (cond ((agent-workspace-remote--cancelling-p project job) (propertize "cancelling…" 'face 'agent-ui-muted))
          ((eq (plist-get job :state) 'runs) (propertize "▶ running" 'face 'agent-ui-success))
          ;; A place is free, and it still waits: for its folder's other job.
          ((and most (>= run most)) (propertize (format "⧗ waiting: %d of %d run" run most) 'face 'agent-ui-warning))
          (t (propertize "⧗ waiting" 'face 'agent-ui-warning)))))

(defun agent-workspace-remote--job-line (project job widths now)
  "JOB's line, PROJECT's, in WIDTHS' columns, at NOW; it's JOB's for its keys.
Another user's has no [Cancel]."
  (let* ((folder (plist-get job :folder))
         (account (plist-get job :account))
         (command (if account "another user's job" (plist-get job :command))))
    (propertize
     (agent-workspace-remote--line
      (append (list (list (propertize (mapconcat (lambda (row) (plist-get row :name)) (plist-get job :rows) ", ")
                                      'face 'bold)
                          (plist-get widths :machine)))
              (when-let* ((width (plist-get widths :for)))
                (list (list (agent-workspace-remote--whose project job) width)))
              (list (list (propertize command 'help-echo command 'face (and account 'agent-ui-muted))
                          (plist-get widths :command)))
              (when-let* ((width (plist-get widths :folder)))
                (list (list (propertize (file-name-nondirectory (directory-file-name folder))
                                        'face 'agent-ui-muted 'help-echo folder)
                            width)))
              (list (list (agent-workspace-remote--time-text job now) (plist-get widths :time))
                    (list (agent-workspace-remote--state-text project job) (plist-get widths :state))
                    (list (unless account
                            (agent-ui-button (propertize "[Cancel]" 'face 'agent-ui-muted)
                                             (lambda () (agent-workspace-remote--job-cancel project job))
                                             "RET: cancel this job, asked first (x)"))
                          8 0))))
     'agent-workspace-remote-job job)))

(defun agent-workspace-remote--job-widths (width)
  "How wide the jobs' columns are in WIDTH: a plist, :command what's left.
Without room, no :folder, then no :for."
  (let ((machine 10) (for 8) (folder 16) (time 8) (state 22) (cancel 8) (gaps 8))
    (let ((left (- width machine time state cancel gaps)))
      (cond ((>= left (+ 12 for 2 folder 2))
             (list :machine machine :for for :folder folder :time time :state state :command (- left for 2 folder 2)))
            ((>= left (+ 12 for 2))
             (list :machine machine :for for :time time :state state :command (- left for 2)))
            (t (list :machine machine :time time :state state :command (max 8 left)))))))

(defun agent-workspace-remote--jobs-lines (project jobs width now)
  "The lines of the jobs' box, JOBS those of PROJECT's machines, at NOW.
WIDTH columns, each cut to them."
  (let ((widths (agent-workspace-remote--job-widths width)))
    (mapcar (lambda (line) (agent-ui-truncate line width))
            (append (list (propertize
                           (agent-workspace-remote--line
                            (append (list (list "Machine" (plist-get widths :machine)))
                                    (when-let* ((for (plist-get widths :for))) (list (list "For" for)))
                                    (list (list "Command" (plist-get widths :command)))
                                    (when-let* ((folder (plist-get widths :folder))) (list (list "Folder" folder)))
                                    (list (list "Time" (plist-get widths :time)) (list "State" (plist-get widths :state) 0))))
                           'face 'bold)
                          (agent-workspace-remote--rule width))
                    (mapcar (lambda (job) (agent-workspace-remote--job-line project job widths now)) jobs)))))

;; ====== THE AGENTS ======

(defun agent-workspace-remote--agent-line (project agent widths now)
  "AGENT's line, on one of PROJECT's machines, in WIDTHS' columns, at NOW."
  (let* ((folder (plist-get agent :folder))
         (account (plist-get agent :account))
         (row (car (plist-get agent :rows)))
         (own (equal (file-name-as-directory folder) (file-name-as-directory (expand-file-name project)))))
    (agent-workspace-remote--line
     (list (list (propertize (plist-get row :name) 'face 'bold) (plist-get widths :machine))
           ;; Another project's may have the name of one here.  Without a name,
           ;; it's one that you started yourself: its command.
           (list (cond (account (agent-workspace-remote--whose project agent))
                       ((not (plist-get agent :agent)) (plist-get agent :command))
                       (own (agent-workspace-remote--whose project agent))
                       (t (plist-get agent :agent)))
                 (plist-get widths :agent))
           (list (unless account
                   (propertize (concat (file-name-nondirectory (directory-file-name folder))
                                       (unless (agent-workspace-remote--own-p (plist-get agent :computer))
                                         (concat ", on " (car (split-string (plist-get agent :computer) "\\.")))))
                               'face 'agent-ui-muted 'help-echo folder))
                 (plist-get widths :project))
           (list (agent-workspace-remote--time-text agent now) (plist-get widths :time))
           (list (if (eq (plist-get agent :state) 'runs)
                     (propertize "▶ running" 'face 'agent-ui-success)
                   (propertize "⧗ starting" 'face 'agent-ui-muted))
                 (plist-get widths :state) 0)))))

(defun agent-workspace-remote--agents-lines (project agents width now)
  "The lines of the agents' box, AGENTS those on PROJECT's machines, at NOW.
WIDTH columns, each cut to them."
  (let* ((left (max 16 (- width 10 8 10 8)))
         (widths (list :machine 10 :agent (/ left 2) :project (- left (/ left 2)) :time 8 :state 10)))
    (mapcar (lambda (line) (agent-ui-truncate line width))
            (append (list (propertize
                           (agent-workspace-remote--line
                            (cl-loop for (title key) in '(("Machine" :machine) ("Agent" :agent) ("Project" :project)
                                                          ("Time" :time) ("State" :state))
                                     collect (list title (plist-get widths key))))
                           'face 'bold)
                          (agent-workspace-remote--rule width))
                    (mapcar (lambda (agent) (agent-workspace-remote--agent-line project agent widths now)) agents)))))

;; ====== ITS COMPONENTS ======

(defun agent-workspace-remote--box (title lines)
  "A box of Agent UI's, TITLE on its border, LINES in it."
  (list :type "panel" :title title :children (list (list :type "text" :text (string-join lines "\n")))))

(defun agent-workspace-remote--pane-components (project ctx)
  "What the machines' pane shows of PROJECT, drawn for CTX: Agent UI's."
  (let* ((rows (or (agent-workspace-remote--project-rows project)
                   (list (agent-workspace-remote--row (agent-workspace-remote--own-name)))))
         (problems (plist-get (gethash project agent-workspace-remote--readings) :problems))
         (jobs (agent-workspace-remote--jobs rows))
         (tally (agent-workspace-remote--tally jobs))
         (agents (agent-workspace-remote--agents rows))
         (width (- (plist-get ctx :width) 4))
         (now (float-time)))
    (cl-flet ((text (string face) (list :type "text" :text (propertize string 'face face))))
      (append
       (list (agent-workspace-remote--box (format "Machines · %d · the last 10 minutes" (length rows))
                                          (agent-workspace-remote--machines-lines project rows width now ctx)))
       (when jobs
         (list (agent-workspace-remote--box
                (format "Jobs · %d on remote machines%s" (car tally)
                        (if (zerop (cdr tally)) "" (format ", %d waiting" (cdr tally))))
                (agent-workspace-remote--jobs-lines project jobs width now))))
       (when agents
         (list (agent-workspace-remote--box (format "Agents · %d on remote machines" (length agents))
                                            (agent-workspace-remote--agents-lines project agents width now))))
       (mapcar (lambda (problem) (text problem 'agent-ui-warning)) problems)
       (when (and (cdr rows) (not (bound-and-true-p server-process)))
         (list (text "The remote machines are read through this Emacs's server: M-x server-start" 'agent-ui-warning)))
       ;; Another user's has no key.
       (when (seq-some (lambda (job) (not (plist-get job :account))) jobs)
         (list (text "RET a job's output · x cancel it" 'agent-ui-muted)))))))

;; ====== SHOWN ======

(define-derived-mode agent-workspace-remote-machines-mode special-mode "Machines"
  "This computer, the project's machines, the jobs and the agents on them.
In their pane on a crew's stage.")

(defun agent-workspace-remote--pane-shown (project)
  "PROJECT's machines' pane is shown: they're read from now on."
  (agent-workspace-remote--readings-start project))

(defun agent-workspace-remote--pane-hidden (project)
  "PROJECT's machines' pane is no longer shown: nothing is read any more."
  (agent-workspace-remote--readings-stop project))

(defun agent-workspace-remote-machines ()
  "Open the machines' pane on the stage of the crew's app here (H)."
  (interactive)
  (agent-workspace-pane-open 'machines))

(defun agent-workspace-remote-machines-read ()
  "Read the machines now, those lost tried again (gr in their pane)."
  (interactive)
  (agent-workspace-remote--readings-now (agent-workspace-remote--here)))

;; ====== A JOB'S KEYS ======

(defun agent-workspace-remote--here ()
  "The project whose machines the current buffer shows."
  (or (agent-workspace-project) (user-error "Not in a crew's machines' pane")))

(defun agent-workspace-remote--job-at ()
  "The job on the line at point in the machines' pane.
A user error if there's none, or if it's another user's of the machine."
  (let* ((at (text-property-not-all (line-beginning-position) (line-end-position) 'agent-workspace-remote-job nil))
         (job (or (and at (get-text-property at 'agent-workspace-remote-job))
                  (user-error "No job on this line"))))
    (when-let* ((account (plist-get job :account)))
      (user-error "It's another user's job, %s's: only they can read or cancel it" account))
    job))

(defun agent-workspace-remote--job-text (project job)
  "JOB of PROJECT's machines in words: \"make test, for ken on atlas\"."
  (substring-no-properties
   (format "%s, for %s on %s" (plist-get job :command) (agent-workspace-remote--whose project job)
           (mapconcat (lambda (row) (plist-get row :name)) (plist-get job :rows) " and "))))

(defun agent-workspace-remote--job-call (operation project job then)
  "Run the command's OPERATION on JOB of PROJECT's, and go on.
THEN is called once it ended, with its status, its output and what it said
on stderr."
  (agent-workspace-remote--call
   project
   (agent-workspace-remote--command
    operation project (plist-get (car (plist-get job :rows)) :machine) (plist-get job :id))
   then))

(defun agent-workspace-remote--said (err)
  "The last thing the command said in ERR, its stderr, without its name."
  (string-remove-prefix "agent-workspace-remote: " (or (car (last (split-string err "\n" t))) "it failed")))

(defun agent-workspace-remote--job-cancel (project job)
  "Cancel JOB of PROJECT's machines, once you say yes.
Its line says so until it's gone."
  (when (y-or-n-p (format "Cancel %s? " (agent-workspace-remote--job-text project job)))
    (let ((readings (gethash project agent-workspace-remote--readings))
          (id (plist-get job :id)))
      (plist-put readings :cancelled (cons (cons id (float-time)) (plist-get readings :cancelled)))
      (agent-workspace-pane-changed project 'machines)
      (agent-workspace-remote--job-call
       "cancel" project job
       (lambda (status _out err)
         (unless (eql status 0)
           (plist-put readings :cancelled (assoc-delete-all id (plist-get readings :cancelled)))
           (message "Not cancelled: %s" (agent-workspace-remote--said err)))
         (agent-workspace-pane-changed project 'machines))))))

(defun agent-workspace-remote-job-cancel ()
  "Cancel the job on the line at point, once you say yes (x in the pane).
Stopped there if it runs, out of the queue if it waits; the command that
sent it ends with the status 130."
  (interactive)
  (agent-workspace-remote--job-cancel (agent-workspace-remote--here) (agent-workspace-remote--job-at)))

;; ====== A JOB'S OUTPUT ======

(defvar-local agent-workspace-remote--output-of nil
  "In a job's output's buffer: (PROJECT . JOB).")

(defvar agent-workspace-remote-output-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "gr") #'agent-workspace-remote-output-read)
    (define-key map (kbd "q") #'quit-window)
    map)
  "Keys in a job's output.")

(define-derived-mode agent-workspace-remote-output-mode special-mode "Output"
  "The last output of a job on a machine."
  (setq-local truncate-lines nil))

(defun agent-workspace-remote--output-insert (out err)
  "Insert OUT, a job's output, then ERR, what it said on stderr, at point.
Their colours as a terminal's, and nothing else of what drives one."
  (let ((start (point)))
    (insert out)
    (unless (string-empty-p err)
      (unless (bolp) (insert "\n"))
      (insert (propertize "\nstderr\n" 'face 'bold) err))
    ;; As text properties: overlays would stay as it's read again.
    (let ((ansi-color-apply-face-function
           (lambda (from to face) (when face (put-text-property from to 'face face)))))
      (ansi-color-apply-on-region start (point)))
    ;; What a progress bar wrote over: its last state stays.
    (goto-char start)
    ;; Run by run: "\r+$" would read a long one again from each of its characters.
    (while (search-forward "\r" nil t)
      (let ((from (1- (point))))
        (skip-chars-forward "\r")
        (when (eolp) (delete-region from (point)))))
    (goto-char start)
    (while (re-search-forward "^.*\r" nil t) (replace-match ""))
    (goto-char (point-max))))

(defun agent-workspace-remote-output-read ()
  "Read the output of this buffer's job again."
  (interactive)
  (pcase-let ((`(,project . ,job) (or agent-workspace-remote--output-of (user-error "Not a job's output")))
              (buffer (current-buffer)))
    (agent-workspace-remote--job-call
     "output" project job
     (lambda (status out err)
       (when (buffer-live-p buffer)
         (with-current-buffer buffer
           ;; Over since: its last output stays.
           (if (and (not (eql status 0)) (> (buffer-size) 0))
               (message "%s" (agent-workspace-remote--said err))
             (let ((inhibit-read-only t))
               (erase-buffer)
               (if (eql status 0)
                   (agent-workspace-remote--output-insert out err)
                 (insert (propertize (agent-workspace-remote--said err) 'face 'agent-ui-muted)))
               (when (zerop (buffer-size))
                 (insert (propertize "No output yet" 'face 'agent-ui-muted)))
               ;; On the text too: over evil's keys, for who has it.
               (put-text-property (point-min) (point-max) 'keymap agent-workspace-remote-output-mode-map)
               (dolist (window (get-buffer-window-list buffer nil t))
                 (set-window-point window (point-max)))))))))))

(defun agent-workspace-remote-job-output ()
  "Show the last output of the job on the line at point (RET in the pane).
In a window at the frame's bottom: gr reads it again, q closes it."
  (interactive)
  (let ((project (agent-workspace-remote--here))
        (job (agent-workspace-remote--job-at)))
    (if (eq (plist-get job :state) 'waits)
        (message "%s waits for its place: no output yet" (plist-get job :command))
      (let ((buffer (get-buffer-create "*machines: a job's output*")))
        (with-current-buffer buffer
          (agent-workspace-remote-output-mode)
          (let ((inhibit-read-only t)) (erase-buffer))
          (setq agent-workspace-remote--output-of (cons project job)
                default-directory project
                header-line-format (string-replace "%" "%%" (concat " " (agent-workspace-remote--job-text project job)
                                                                    " · gr read it again · q close")))
          (agent-workspace-remote-output-read))
        (select-window (display-buffer-in-side-window buffer '((side . bottom) (window-height . 0.35))))))))

(provide 'agent-workspace-remote-pane)

;;; agent-workspace-remote-pane.el ends here
