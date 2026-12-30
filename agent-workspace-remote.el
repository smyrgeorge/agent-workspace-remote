;;; agent-workspace-remote.el --- Remote machines for a crew of coding agents  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace-remote
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (agent-workspace "0.1.0"))
;; Keywords: tools, convenience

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

;; Remote machines for an Agent workspace crew, over SSH: its heavy jobs
;; (builds, test suites) run there, and its agents, while Emacs, the crew and
;; its issues stay on your computer.  Built on Agent workspace's
;; public interface (github.com/smyrgeorge/agent-workspace).
;;
;; Being built: for now there's a shell command, bin/agent-workspace-remote,
;; which runs a command on a machine that the project lists in its crew.json
;; and that you trust, on a copy of a folder, asking this Emacs which one;
;; and a pane on every crew's stage, the machines' (H), with what each of
;; them and this computer is doing.  A flow's step with a runs-on: has its
;; command run by that shell command.  An agent whose role has one works there,
;; its worktree synced around each of its turns.
;;
;; Loading this file adds that pane, a bar on the stage: nothing is read, nor
;; connected to, before you open it.  It sets `agent-workspace-runs-on-function'
;; for the flows, and `agent-workspace-agent-runs-on-function' for the agents,
;; unless they're set, and adds to `agent-workspace-work-elsewhere-functions'
;; and `agent-workspace-repository-elsewhere-functions'.
;; The rest is loaded as it's first used:
;;
;;   agent-workspace-remote-machines.el  the machines a project lists
;;   agent-workspace-remote-trust.el     those you trust, and asking you
;;   agent-workspace-remote-request.el   the shell command's questions
;;   agent-workspace-remote-crew.el      what an agent there may ask for
;;   agent-workspace-remote-readings.el  what each machine is doing
;;   agent-workspace-remote-pane.el      the machines' pane, and its jobs
;;   agent-workspace-remote-flows.el     a flow's commands on a machine
;;   agent-workspace-remote-agents.el    an agent's place on a machine
;;   agent-workspace-remote-work.el      its work that's still on a machine
;;   agent-workspace-remote-turns.el     its files synced around its turns, in
;;                                       an Emacs of its own
;;
;; Its documentation: docs/ (github.com/smyrgeorge/agent-workspace-remote).

;;; Code:

(require 'agent-workspace)

(defgroup agent-workspace-remote nil
  "Remote machines for a crew of coding agents, over SSH."
  :group 'agent-workspace
  :prefix "agent-workspace-remote-")

(autoload 'agent-workspace-remote-request "agent-workspace-remote-request")
(autoload 'agent-workspace-remote-trust "agent-workspace-remote-trust" nil t)
(autoload 'agent-workspace-remote--flow-command "agent-workspace-remote-flows")
(autoload 'agent-workspace-remote--agent-place "agent-workspace-remote-agents")
(autoload 'agent-workspace-remote--work-elsewhere "agent-workspace-remote-work")
(autoload 'agent-workspace-remote--repository-elsewhere "agent-workspace-remote-work")
(autoload 'agent-workspace-remote-bring-back "agent-workspace-remote-work" nil t)
(autoload 'agent-workspace-remote-give-up "agent-workspace-remote-work" nil t)

;; Agent workspace's, loaded with its parts, maybe after this.
(defvar agent-workspace-runs-on-function)
(defvar agent-workspace-agent-runs-on-function)

(defun agent-workspace-remote--connect ()
  "Have Agent workspace run flows' commands and agents on machines by this.
A function set already, yours or another package's, stays.  And nothing of an
agent's worktree is changed while its work is on a machine: from the start,
as an Emacs before this one may have left some there.
`agent-workspace-remote-unload-function' undoes it."
  (unless (bound-and-true-p agent-workspace-runs-on-function)
    (setq agent-workspace-runs-on-function #'agent-workspace-remote--flow-command))
  (unless (bound-and-true-p agent-workspace-agent-runs-on-function)
    (setq agent-workspace-agent-runs-on-function #'agent-workspace-remote--agent-place))
  (add-hook 'agent-workspace-work-elsewhere-functions #'agent-workspace-remote--work-elsewhere)
  (add-hook 'agent-workspace-repository-elsewhere-functions #'agent-workspace-remote--repository-elsewhere))

(agent-workspace-remote--connect)

(defconst agent-workspace-remote--program
  (expand-file-name "bin/agent-workspace-remote" (file-name-directory (or load-file-name buffer-file-name)))
  "The command bin/agent-workspace-remote, its full path.")

;; ====== THE MACHINES' PANE ======

(autoload 'agent-workspace-remote-machines "agent-workspace-remote-pane" nil t)
(autoload 'agent-workspace-remote-machines-read "agent-workspace-remote-pane" nil t)
(autoload 'agent-workspace-remote-job-output "agent-workspace-remote-pane" nil t)
(autoload 'agent-workspace-remote-job-cancel "agent-workspace-remote-pane" nil t)
(autoload 'agent-workspace-remote-machines-mode "agent-workspace-remote-pane")
(autoload 'agent-workspace-remote--pane-line "agent-workspace-remote-pane")
(autoload 'agent-workspace-remote--pane-components "agent-workspace-remote-pane")
(autoload 'agent-workspace-remote--pane-shown "agent-workspace-remote-pane")
(autoload 'agent-workspace-remote--pane-hidden "agent-workspace-remote-pane")

(defvar agent-workspace-remote-machines-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'agent-workspace-remote-job-output)
    (define-key map (kbd "<return>") #'agent-workspace-remote-job-output)
    (define-key map (kbd "x") #'agent-workspace-remote-job-cancel)
    (define-key map (kbd "gr") #'agent-workspace-remote-machines-read)
    map)
  "Keys in the machines' pane, over the app's.")

(agent-workspace-pane-add 'machines
  :title "Machines" :icon "M"
  :mode 'agent-workspace-remote-machines-mode
  :key "H" :command 'agent-workspace-remote-machines :label "the machines"
  :labels '((agent-workspace-remote-job-output . "a job's output")
            (agent-workspace-remote-job-cancel . "cancel a job")
            (agent-workspace-remote-machines-read . "read them now"))
  :line #'agent-workspace-remote--pane-line
  :components #'agent-workspace-remote--pane-components
  :shown #'agent-workspace-remote--pane-shown
  :hidden #'agent-workspace-remote--pane-hidden)

(defun agent-workspace-remote-unload-function ()
  "Agent workspace remote unloaded (`unload-feature'): its pane removed.
A flow's commands and agents aren't run by it any more.  nil: the rest of
the unloading as usual."
  (agent-workspace-pane-remove 'machines)
  (remove-hook 'agent-workspace-work-elsewhere-functions #'agent-workspace-remote--work-elsewhere)
  (remove-hook 'agent-workspace-repository-elsewhere-functions #'agent-workspace-remote--repository-elsewhere)
  (when (eq agent-workspace-runs-on-function #'agent-workspace-remote--flow-command)
    (setq agent-workspace-runs-on-function nil))
  (when (eq agent-workspace-agent-runs-on-function #'agent-workspace-remote--agent-place)
    (setq agent-workspace-agent-runs-on-function nil))
  nil)

(provide 'agent-workspace-remote)

;;; agent-workspace-remote.el ends here
