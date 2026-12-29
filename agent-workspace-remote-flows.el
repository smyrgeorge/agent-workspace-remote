;;; agent-workspace-remote-flows.el --- A crew's flows running their commands on a machine  -*- lexical-binding: t; -*-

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

;; A step of a flow with a runs-on: has its command, or its merge's suite, run
;; on another machine.  Agent workspace asks `agent-workspace-runs-on-function'
;; for a local command that has it run there: here, bin/agent-workspace-remote
;; run, on the first of the project's machines with that label.
;;
;; The command that the flow's file has, and the values of its variables, are
;; arguments, quoted: no shell here reads them as its own.

;;; Code:

(require 'server)
(require 'agent-workspace-remote)

(defun agent-workspace-remote--flow-server ()
  "The variable that has emacsclient ask this Emacs: \"NAME=FILE\".
A user error if its server doesn't run."
  (unless (process-live-p server-process)
    (user-error "This Emacs's server doesn't run, and agent-workspace-remote asks it which machine to use: M-x server-start"))
  (if server-use-tcp
      (concat "EMACS_SERVER_FILE=" (expand-file-name server-name server-auth-dir))
    (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))))

(defun agent-workspace-remote--flow-command (command label project variables)
  "The command for bash here that runs COMMAND on a machine of PROJECT.
One with LABEL, on a copy of the folder it's run in, with those of
VARIABLES, names, that are set.  For `agent-workspace-runs-on-function'."
  (unless (file-executable-p agent-workspace-remote--program)
    (user-error "%s isn't there to run: install agent-workspace-remote with its bin folder"
                (abbreviate-file-name agent-workspace-remote--program)))
  ;; exec: told to end, it's the command itself that is, and stops the one
  ;; on the machine.
  (concat "exec "
          (mapconcat #'shell-quote-argument
                     (append (list "env" (agent-workspace-remote--flow-server)
                                   agent-workspace-remote--program "run" "--on" label
                                   "--project" (directory-file-name (expand-file-name project)))
                             (mapcan (lambda (name) (list "--env" name)) (copy-sequence variables))
                             (list "--bash" "--" command))
                     " ")))

(provide 'agent-workspace-remote-flows)

;;; agent-workspace-remote-flows.el ends here
