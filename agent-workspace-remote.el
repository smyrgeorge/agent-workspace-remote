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
;; (builds, test suites) run there, and later its agents, while Emacs, the
;; crew and its issues stay on your computer.  Built on Agent workspace's
;; public interface (github.com/smyrgeorge/agent-workspace).
;;
;; Being built: for now there's a shell command, bin/agent-workspace-remote,
;; which runs a command on a machine that the project lists in its crew.json
;; and that you trust, on a copy of a folder.  It asks this Emacs which one.
;; Loading this file changes nothing; the rest is loaded as it's first used:
;;
;;   agent-workspace-remote-machines.el  the machines a project lists
;;   agent-workspace-remote-trust.el     those you trust, and asking you
;;   agent-workspace-remote-request.el   the shell command's questions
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

(provide 'agent-workspace-remote)

;;; agent-workspace-remote.el ends here
