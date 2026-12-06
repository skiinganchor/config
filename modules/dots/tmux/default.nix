{ pkgs, config, ... }:
let
  # extrakto's `all` mode lists the filters' hits in reverse filter order, which
  # buries URLs below paths and quotes. Re-sort so scheme-prefixed hits lead.
  extrakto = pkgs.tmuxPlugins.extrakto.overrideAttrs (_old: {
    postPatch = ''
      ${pkgs.python3}/bin/python3 - <<'PY'
      import pathlib

      nl, bs = chr(10), chr(92)
      p = pathlib.Path("extrakto_plugin.py")
      s = p.read_text()
      old = "    res.reverse()" + nl + '    return "' + bs + 'n".join([s for s in OrderedDict.fromkeys(res)])'
      new = (
          "    res = list(OrderedDict.fromkeys(reversed(res)))"
          + nl
          + "    res.sort(key=lambda v: not re.search(r'(https?|git|ssh|s?ftp|file)://|git@', v))"
          + nl
          + '    return "' + bs + 'n".join(res)'
      )
      assert old in s, "extrakto patch anchor not found"
      p.write_text(s.replace(old, new, 1))
      PY
    '';
  });

  # fzf runs from the tmux server and from display-popup, neither of which sees the
  # shell's FZF_DEFAULT_OPTS (extrakto even strips it on purpose). Same palette as
  # programs.fzf.colors in modules/dots/zsh/default.nix.
  fzf = pkgs.writeShellScriptBin "fzf-nord" ''
    exec ${pkgs.fzf}/bin/fzf \
      --color bg:#2E3440,bg+:#434C5E,fg:#D8DEE9,fg+:#D8DEE9,header:#4C566A,hl:#A3BE8C,hl+:#A3BE8C,info:#4C566A,marker:#EBCB8B,pointer:#BF616A,prompt:#81A1C1,spinner:#4C566A \
      "$@"
  '';

  # Pick a URL off the screen without a mouse. The tmux server's PATH is minimal
  # (no fzf, not even tmux itself), so every binary has to be an absolute store path.
  urlPicker = pkgs.writeShellApplication {
    name = "tmux-open-url";
    runtimeInputs = with pkgs; [
      tmux
      gnugrep
      gnused
      gawk
      coreutils
    ];
    text = ''
      tmux capture-pane -pJ -S -2000 \
        | grep -oE 'https?://[^]["<>()[:space:]]+' \
        | sed 's/[.,;:]*$//' \
        | awk '!seen[$0]++' \
        | ${fzf}/bin/fzf-nord --reverse --prompt='open> ' \
        | while read -r url; do
            ${if pkgs.stdenv.isDarwin then "open" else "${pkgs.xdg-utils}/bin/xdg-open"} "$url" || true
          done
    '';
  };

  # tmux only dims cells that use the default colour, so app-painted palette
  # colours (indexed, not truecolor) get dimmed by remapping the palette instead:
  # the dimmed palette is the global default, the active pane overrides it with
  # the real theme colours. ghostty only exists on darwin, so the NixOS hosts fall
  # back to a stub carrying the same background (nord0) the script parses out.
  nordTheme =
    if pkgs.stdenv.isDarwin then
      "${pkgs.ghostty-bin}/Applications/Ghostty.app/Contents/Resources/ghostty/themes/nord"
    else
      toString (pkgs.writeText "nord-theme" "background = #2e3440\n");
  paneDim = pkgs.writeShellScriptBin "tmux-pane-dim" ''
    theme=${nordTheme}
    tmux=${pkgs.tmux}/bin/tmux
    sed=${pkgs.gnused}/bin/sed

    active=$($tmux display -p '#{pane_id}')
    [ -n "$active" ] || exit 0
    prev=$($tmux show-options -gqv @dim_active 2>/dev/null || true)

    bg=$($sed -nE 's/^background = #([0-9a-f]{6})$/\1/p' "$theme")
    br=$((16#''${bg:0:2}))
    bgr=$((16#''${bg:2:2}))
    bb=$((16#''${bg:4:2}))

    # 55% of the way back towards the background
    dim() {
      local r=$((16#''${1:0:2})) g=$((16#''${1:2:2})) b=$((16#''${1:4:2}))
      printf '#%02x%02x%02x' $(((r * 45 + br * 55) / 100)) $(((g * 45 + bgr * 55) / 100)) $(((b * 45 + bb * 55) / 100))
    }

    cmds=(set -g @dim_active "$active")
    # a killed pane leaves a stale @dim_active, and one bad target would abort
    # the whole chained command list
    panes=$($tmux list-panes -a -F '#{pane_id}')
    if [ -n "$prev" ] && [ "$prev" != "$active" ] && [[ " $panes " == *" $prev "* ]]; then
      cmds+=(\; set -p -u -t "$prev" pane-colours)
    fi
    while read -r idx hex; do
      [ -n "$idx" ] || continue
      cmds+=(\; set -g "pane-colours[$idx]" "$(dim "$hex")")
      cmds+=(\; set -p -t "$active" "pane-colours[$idx]" "#$hex")
    done <<< "$($sed -nE 's/^palette = ([0-9]+)=#([0-9a-f]{6})$/\1 \2/p' "$theme")"

    "$tmux" "''${cmds[@]}"
  '';
in
{
  home.packages = with pkgs; [
    tmux
    urlPicker
  ];
  programs.tmux = {
    enable = true;
    sensibleOnTop = false;
    extraConfig = ''
      set -g default-terminal "xterm-256color"
      set -ag terminal-overrides ",xterm-256color:RGB"
      # let pi distinguish Shift/Ctrl+Enter from plain Enter through tmux
      set -g extended-keys on
      set -g extended-keys-format csi-u
      # Ghostty is started by launchd, so the tmux server inherits a bare
      # /usr/bin:/bin PATH. Pushing the (also bare) client PATH in via
      # update-environment does not help; drop it so the server keeps the PATH
      # set below.
      set -gu update-environment
      set-option -g default-shell ${pkgs.zsh}/bin/zsh
      set -g status-keys vi


      set-window-option -g mode-keys vi
      bind h select-pane -L
      bind j select-pane -D
      bind k select-pane -U
      bind l select-pane -R

      # -r: cycle windows with repeated n/p instead of re-pressing the prefix
      bind -r n next-window
      bind -r p previous-window

      # -r keeps the prefix open, so HHH resizes without re-pressing the prefix
      bind -r H resize-pane -L 5
      bind -r J resize-pane -D 5
      bind -r K resize-pane -U 5
      bind -r L resize-pane -R 5

      bind-key x kill-pane

      # Ctrl-h/j/k/l inside nvim is handled by the tmux-navigator plugin, which
      # calls select-pane itself. No root-table bindings here: they would eat the
      # readline keys (C-l clear, C-k kill-line, C-h backspace) in a shell pane.
      # From a shell, use prefix h/j/k/l.
      bind-key -T copy-mode-vi C-h select-pane -L
      bind-key -T copy-mode-vi C-j select-pane -D
      bind-key -T copy-mode-vi C-k select-pane -U
      bind-key -T copy-mode-vi C-l select-pane -R

      set -g set-titles-string ' #{pane_title} '

      bind-key / copy-mode \; send-key ?

      bind -n M-Left select-pane -L
      bind -n M-Right select-pane -R
      bind -n M-Up select-pane -U
      bind -n M-Down select-pane -D
      set -g mouse on
      set-option -g visual-activity off
      set-option -g visual-bell off
      set-option -g visual-silence off
      set-window-option -g monitor-activity off
      set-window-option -g mode-style bg=#EBCB8B,fg=#2E3440
      set-window-option -g window-status-current-style bg=green,fg=black
      # window (tab) label: cwd basename · running command
      setw -g window-status-format ' #I:#{=/10/…:#{b:pane_current_path}} · #{pane_current_command}#F '
      setw -g window-status-current-format ' #I:#{=/10/…:#{b:pane_current_path}} · #{pane_current_command}#F '
      set-window-option -g window-status-style fg=green
      set-option -g renumber-windows on

      # source-file only adds/overrides; bindings deleted from this file stay in the
      # running server until it is killed, so a key can look stuck after a reload
      bind-key r source-file ~/.config/tmux/tmux.conf \; display-message "tmux.conf reloaded."


      # remap prefix from 'C-b' to backtick; C-s was the old prefix but terminals
      # swallow it as XOFF
      unbind C-b
      set -g prefix '`'
      # prefix twice sends a literal backtick through to the pane
      bind-key '`' send-prefix

      set-option -g bell-action none
      set -g status-position bottom
      set -g status-justify left
      set -g status-bg colour8
      set -g status-fg blue
      set -g status-right ' #(cd #{pane_current_path}; git rev-parse --abbrev-ref HEAD)    #{=50:pane_current_path}   %b %d %H:%M '
      set -g status-right-length 200
      set -g status-left '''
      set -sg escape-time 0
      # let pi's OSC 777 notifications reach Ghostty even when the pane is hidden
      set -g allow-passthrough all

      # default 2000 lines is not enough to scroll back through pi output or a build log
      set -g history-limit 50000
      # copy-mode yanks go to the system clipboard over OSC 52, so they also work
      # when the pane is an SSH session to another host
      set -g set-clipboard on

      # fuzzy-grab any word/path/URL already on the screen: enter copies it,
      # tab inserts it into the current pane
      set -g @extrakto_key 'Tab'
      # display-popup inherits the *client* env (Ghostty's bare launchd PATH), not
      # the PATH above, so fzf has to be given as an absolute path
      set -g @extrakto_fzf_tool "${fzf}/bin/fzf-nord"
      bind-key u display-popup -E -w 90% -h 45% "${urlPicker}/bin/tmux-open-url"

      # yank and extrakto are sourced here instead of via programs.tmux.plugins
      # because their run-shell calls `tmux`/`fzf` at load time and has to see
      # this PATH.
      set-environment -g PATH "${config.home.profileDirectory}/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      run-shell ${pkgs.tmuxPlugins.yank}/share/tmux-plugins/yank/yank.tmux
      run-shell ${extrakto}/share/tmux-plugins/extrakto/extrakto.tmux

      set -g base-index 1
      setw -g pane-base-index 1
      # the 0-9 binds only reach one-digit windows; this prompts for any index
      bind-key g command-prompt -p "window:" "select-window -t ':%%'"
      set -g pane-border-format " #P: #{pane_current_command} "

      # Inactive panes: dim the default cell style. tmux can't repaint colours an
      # app sets itself, so only default-coloured text visibly dims.
      set -g window-style fg=#4C566A
      # fg=terminal (colour 9); `default` is colour 8 and tty.c treats an active
      # 8 as unset, which would fall back to window-style and dim every pane
      set -g window-active-style fg=terminal

      # app-set palette colours in non-active panes (see paneDim)
      set-hook -g after-select-pane "run-shell -b '${paneDim}/bin/tmux-pane-dim'"
      set-hook -g after-select-window "run-shell -b '${paneDim}/bin/tmux-pane-dim'"
      set-hook -g after-new-window "run-shell -b '${paneDim}/bin/tmux-pane-dim'"
      set-hook -g after-split-window "run-shell -b '${paneDim}/bin/tmux-pane-dim'"
      set-hook -g after-new-session "run-shell -b '${paneDim}/bin/tmux-pane-dim'"
      run-shell -b '${paneDim}/bin/tmux-pane-dim'
    '';
  };
}
