# the agent shims (see /opt/sbx-tmux/bin/sbx-tmux-shim) go first on PATH, so a
# claude or codex typed in a login shell lands in tmux as well
case ":$PATH:" in *:/opt/sbx-tmux/bin:*) ;; *) PATH=/opt/sbx-tmux/bin:$PATH ;; esac
# interactive login shells outside tmux land in the sbx session (the shells
# tmux starts in its panes are login shells too, hence $TMUX); if the attach
# fails, the shell stays
case $- in
  *i*)
    if [ -z "${TMUX:-}" ] && [ -t 0 ]; then
      sbx-tmux-attach && exit
    fi ;;
esac
