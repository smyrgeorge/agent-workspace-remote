;;; agent-workspace-remote-test-agent.el --- Agents for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of bin/agent-workspace-remote agent share: a program started
;; on a machine, its input open here, and what it answered.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(defconst agent-workspace-remote-test-agent--answers
  "awk '{ print \"answer \" $0; fflush(); print \"note \" NR >\"/dev/stderr\"; fflush(\"/dev/stderr\") }'"
  "A program, for sh, that answers each line it reads, with a note on stderr.")

(defun agent-workspace-remote-test-agent--start (machine script &rest args)
  "Start the operation `agent' on MACHINE: SCRIPT run by sh, with ARGS.
Its process, whose input is open, for `agent-workspace-remote-test-command-end'."
  (let* ((default-directory (agent-workspace-remote-test-run--project))
         (process-environment (agent-workspace-remote-test-environment
                               (agent-workspace-remote-test-machine-path machine)))
         (err (make-temp-file "err"))
         (process (make-process :name "agent-workspace-remote" :buffer (generate-new-buffer " *agent*")
                                :connection-type 'pipe :noquery t :sentinel #'ignore :coding 'utf-8-unix
                                :command `("sh" "-c" "exec \"$@\" 2>\"$0\"" ,err
                                           ,agent-workspace-remote-test-command
                                           "agent" "--on" "heavy" "--" "sh" "-c" ,script "sh" ,@args))))
    (process-put process 'err err)
    process))

(defun agent-workspace-remote-test-agent--answers (process count)
  "Wait until PROCESS has written COUNT lines, and return its lines."
  (cl-flet ((lines () (with-current-buffer (process-buffer process)
                        (split-string (buffer-string) "\n" t))))
    (agent-workspace-remote-test-wait
     (lambda () (or (not (process-live-p process))
                    (with-current-buffer (process-buffer process)
                      (>= (count-lines (point-min) (point-max)) count))))
     (format "%d lines didn't come: %s" count (agent-workspace-remote-test-command-err process)))
    (lines)))

(defun agent-workspace-remote-test-agent--exchange (process from to)
  "Send PROCESS the lines FROM to TO, one after the other's answer."
  (cl-loop for i from from to to
           do (process-send-string process (format "line %d\n" i))
           do (agent-workspace-remote-test-agent--answers process i)))

(defun agent-workspace-remote-test-agent--numbered (prefix to)
  "The lines PREFIX 1 to PREFIX TO."
  (cl-loop for i from 1 to to collect (format "%s%d" prefix i)))

(defun agent-workspace-remote-test-agent--ends (process status &optional err)
  "PROCESS ends with STATUS, having said ERR, a regexp; what it wrote."
  (let ((end (agent-workspace-remote-test-command-end process)))
    (should (equal (list status (plist-get end :err)) (list (plist-get end :status) (plist-get end :err))))
    (when err (should (string-match-p err (plist-get end :err))))
    end))

(defun agent-workspace-remote-test-agent--of (process prefix)
  "The lines PROCESS has written that start with PREFIX."
  (agent-workspace-remote-test-jobs--lines
   (with-current-buffer (process-buffer process) (buffer-string)) prefix))

(defun agent-workspace-remote-test-agent--said (process text)
  "How many times PROCESS has said TEXT on stderr."
  (with-temp-buffer
    (insert (agent-workspace-remote-test-command-err process))
    (how-many (regexp-quote text) (point-min))))

(provide 'agent-workspace-remote-test-agent)
;;; agent-workspace-remote-test-agent.el ends here
