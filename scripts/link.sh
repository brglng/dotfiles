#!/bin/bash
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -e
fi

source "scripts/util.sh"

function update_alacritty_toml {
    mkdir -p "$HOME/.config/alacritty"
    update_file "#" "$HOME/.config/alacritty/alacritty.toml" "$(cat << EOF
import = [
    $PWD/config/alacritty/alacritty.toml
]
EOF
)"
}

function update_bashrc {
    update_file "#" "$1" "$(cat << EOF
export BRGLNG_DOTFILES_DIR=$PWD
[[ -s "$HOME/.profile" ]] && source "$HOME/.profile"
[[ -r "\$BRGLNG_DOTFILES_DIR/profile" ]] && . "\$BRGLNG_DOTFILES_DIR/profile"
[[ -r "\$BRGLNG_DOTFILES_DIR/bashrc" ]] && . "\$BRGLNG_DOTFILES_DIR/bashrc"
EOF
)"
}

function update_ghostty_config {
    mkdir -p "$HOME/.config/ghostty"
    update_file "#" "$HOME/.config/ghostty/config" "$(cat << EOF
config-file = $PWD/config/ghostty/config
EOF
)"
}

function update_gitconfig {
    update_file "#" "$HOME/.gitconfig" "$(cat << EOF
[include]
	path = "$PWD/gitconfig"
[core]
	excludesfile = "$PWD/gitignore_global"
EOF
)"
}

function update_kitty_conf {
    mkdir -p "$HOME/.config/kitty"
    update_file "#" "$HOME/.config/kitty/kitty.conf" "$(cat << EOF
include $PWD/config/kitty/kitty.conf
EOF
)"
}

function update_gvimrc {
    update_file '"' "$HOME/.gvimrc" "$(cat << EOF
source $PWD/gvimrc
EOF
)"
}

function update_nushell_env {
    update_file "#" "$1" "$(cat << EOF
\$env.BRGLNG_DOTFILES_DIR = "$PWD"
source "$PWD/config/nushell/env.nu"
EOF
)"
}

function update_nushell_config {
    update_file "#" "$1" "$(cat << EOF
source "$PWD/config/nushell/config.nu"
EOF
)"
}

function update_nvim_init_lua {
    update_file "--" "$HOME/.config/nvim/init.lua" "$(cat << EOF
vim.env.BRGLNG_DOTFILES_DIR="$PWD"
dofile(vim.env.BRGLNG_DOTFILES_DIR .. "/config/nvim/init.lua")
EOF
)"
}

function update_profile {
    update_file "#" "$HOME/.profile" "$(cat << EOF
export BRGLNG_DOTFILES_DIR=$PWD
[[ -s "\$BRGLNG_DOTFILES_DIR/profile" ]] && . "\$BRGLNG_DOTFILES_DIR/profile"
EOF
)"
}

function update_tmux_conf {
    update_file "#" "$HOME/.tmux.conf" "$(cat << EOF
set-environment -g BRGLNG_DOTFILES_DIR "$PWD"
source-file "$PWD/tmux.conf"
EOF
)"
}

function update_vimrc {
    update_file '"' "$HOME/.vimrc" "$(cat << EOF
source $PWD/config/nvim/init.vim
EOF
)"
}

function update_wezterm {
    mkdir -p "$HOME/.config/wezterm"
    local created
    created=$(update_file "--" "$HOME/.config/wezterm/wezterm.lua" "$(cat << EOF
BRGLNG_DOTFILES_DIR = "$PWD"
package.path = BRGLNG_DOTFILES_DIR .. "/config/wezterm/?.lua;"
    .. BRGLNG_DOTFILES_DIR .. "/config/wezterm/?/init.lua;"
    .. package.path
config = dofile(BRGLNG_DOTFILES_DIR .. "/config/wezterm/wezterm.lua")
EOF
)")

    # Only a freshly created file needs the final `return`; if the file already
    # existed the user is expected to keep their own `return config` below the
    # marker block so they can add custom content.
    if [[ "$created" = "created" ]]; then
        echo "return config" >> "$HOME/.config/wezterm/wezterm.lua"
    fi
}

function update_zprofile {
    update_file "#" "$HOME/.zprofile" "$(cat << EOF
[[ -s "$HOME/.profile" ]] && source "$HOME/.profile"
export BRGLNG_DOTFILES_DIR=$PWD
[[ -r "\$BRGLNG_DOTFILES_DIR/profile" ]] && . "\$BRGLNG_DOTFILES_DIR/profile"
EOF
)"
}

function update_zshrc {
    update_file "#" "$HOME/.zshrc" "$(cat << EOF
export BRGLNG_DOTFILES_DIR=$PWD
[[ -r "\$BRGLNG_DOTFILES_DIR/zshrc" ]] && . "\$BRGLNG_DOTFILES_DIR/zshrc"
EOF
)"
}

function link_herdr_tab_labels_plugin() {
    local plugin_id="brglng.tab-labels"
    local plugin_path="$PWD/herdr/tab-labels"

    command -v herdr >/dev/null 2>&1 || return 0
    if ! herdr status server >/dev/null 2>&1; then
        log_warn "Herdr server is not running; rerun scripts/link.sh while Herdr is running to link the tab-label plugin."
        return 0
    fi

    herdr plugin link "$plugin_path" --enabled
    herdr plugin action invoke "$plugin_id.start"
}

function link_herdr_app() {
    local app_home="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
    local path
    for path in keys.json settings.json layouts/brglng.json \
        themes/rose-pine.json themes/rose-pine-dawn.json \
        mods/brglng-spaces \
        mods/brglng-agents/main.js mods/brglng-agents/mod.json \
        mods/brglng-tabs \
        mods/brglng-tabs \
        mods/brglng-prefix \
        mods/brglng-system-toast; do
        link "config/herdr-app/$path" "$app_home/$path"
    done
    link "config/herdr-core/config.toml" "$HOME/.config/herdr-core/config.toml"
    if [[ ! -x "$HOME/Applications/Herdr Notifications.app/Contents/MacOS/HerdrNotifications" ]]; then
        log_warn "Herdr system toasts need the local helper. Run: bash config/herdr-app/mods/brglng-system-toast/install.sh"
    fi
}

function link_common() {
    # link "config/alacritty/colors"
    link "config/neovide"
    # link "config/powerline"
    link "config/kitty/themes"
    link "config/kitty/dark-theme.auto.conf"
    link "config/kitty/light-theme.auto.conf"
    link "config/kitty/no-preference-theme.auto.conf"
    link "config/starship.toml"

    link "gemini/antigravity-cli/settings.json"
    link "pi/agent/antigravity-bridge/config.json"
    link "pi/agent/extensions/contextual-ctrl-c.ts"
    link "pi/agent/extensions/disable-questionnaire.ts"
    link "pi/agent/extensions/osc7501.ts"
    link "pi/agent/extensions/escape-system-prompt-slashes.ts"
    link "pi/agent/extensions/pi-auto-review/config.json"
    link "pi/agent/extensions/pi-bailian/config.json"
    link "pi/agent/extensions/pi-custom-providers/poe.json"
    link "pi/agent/extensions/pi-currency-cost/config.json"
    link "pi/agent/extensions/pi-permission-groups/config.json"
    link "pi/agent/extensions/pi-permission-system/config.json"
    link "pi/agent/extensions/pi-prompt-emulated-tool-call/config.json"
    link "pi/agent/extensions/pi-sandbox/config.json"
    link "pi/agent/extensions/pi-session-sync/config.json"
    link "pi/agent/extensions/subagent/config.json"
    link "pi/agent/skills"
    link "pi/acp.json"
    link "pi/agent/APPEND_SYSTEM.md"
    link "pi/agent/hermes-memory-config.json"
    link "pi/agent/keybindings.json"
    link "pi/agent/mcp.json"
    link "pi/agent/models.json"
    link "pi/agent/open-tui.json"
    link "pi/agent/pi-cc-extensions.json"
    link "pi/agent/pi-zen-frame.json"
    link "pi/agent/sandbox.json"
    link "pi/agent/settings.json"
    link "pi/agent/zentui.json"
    link "pi-lens/config.json"

    link "herdr/config.toml" "$HOME/.config/herdr/config.toml"
    link_herdr_tab_labels_plugin

    link "clang-format"
    link "zimrc"

    # update_alacritty_toml
    update_ghostty_config
    update_gitconfig
    update_gvimrc
    update_kitty_conf
    update_nvim_init_lua
    update_profile
    update_tmux_conf
    update_vimrc
    update_wezterm
    update_zprofile
    update_zshrc
}

function link_linux() {
    update_bashrc           "$HOME/.bashrc"
    update_nushell_env      "$HOME/.config/nushell/env.nu"
    update_nushell_config   "$HOME/.config/nushell/config.nu"
    link_common
}

function link_mac() {
    update_bashrc           "$HOME/.bash_profile"
    update_nushell_env      "$HOME/Library/Application Support/nushell/env.nu"
    update_nushell_config   "$HOME/Library/Application Support/nushell/config.nu"
    link_common
    link_herdr_app
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    case $(uname -s) in
        Linux) link_linux ;;
        Darwin) link_mac ;;
    esac
fi

# vim: ts=8 sts=4 sw=4 et
