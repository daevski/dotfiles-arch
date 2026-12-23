# Claude Code Context for Dotfiles Repository

## Repository Overview

This is a personal dotfiles repository containing configuration files for a Linux system (Arch Linux, rolling release). The repository uses Git for version control and tracks window manager configurations, system settings, and shell configurations.

David is standardizing on **Arch + systemd + Niri** for personal machines. The laptop is already on that stack (installed 2026-12-21). The desktop is still Artix/OpenRC until it is wiped and follows [[arch-install]]. Artix and NixOS are not the current target.

## Window Managers in Use

**Niri** is the daily-driver tiling compositor (scrollable workspaces), picked at Lemurs.

Mango configs may still exist in this repo from an earlier trial. Mango is not preferred and is not installed. Hyprland and Sway configs also exist and are not run. Several Hyprland-ecosystem tools (`hypridle`, `hyprlock`) are used as standalone utilities with Niri.

### Key Configuration Locations

- Niri: [.config/niri/config.kdl](.config/niri/config.kdl)
- Hyprland idle/lock (standalone): [.config/hypr/hypridle.conf](.config/hypr/hypridle.conf), [.config/hypr/hyprlock.conf](.config/hypr/hyprlock.conf)
- Hyprland compositor and Sway configs may still exist in the repo and are not run
- Mango configs may still exist in the repo and are not run

### Init System Note

PID 1 is **systemd**. Login is **lemurs** (`display-manager.service` → `lemurs.service`). PipeWire, WirePlumber, ssh-agent, and hypridle are systemd user units, not Niri spawn lines. Restart a user daemon with `systemctl --user restart <unit>` (for example `systemctl --user restart hypridle.service`). `systemctl --user` is available.

## Important Context and Patterns

### Niri-Specific Details

1. **App ID Case Sensitivity**: Window rules in Niri use regex patterns that are case-sensitive. Always verify the actual App ID using:
   ```bash
   niri msg windows
   ```
   Example: VS Code reports as "Code" (capital C), not "code".

2. **Reloading Configuration**: After editing Niri config, reload with:
   ```bash
   niri msg action load-config-file
   ```

3. **Window Rules**: Located at the bottom of config.kdl, use KDL syntax:
   ```kdl
   window-rule {
       match app-id=r#"^AppID$"#
       default-column-width { proportion 1.0; }
   }
   ```

### Display Setup

- Desktop: dual monitors. Laptop: built-in panel.
- CapsLock is an extra Super/Mod key (`xkb` option `caps:super` in Niri).

### Common Components

- **Terminal**: Alacritty
- **Launcher**: rofi
- **Bar**: waybar
- **Screen Lock**: hyprlock
- **Idle Management**: hypridle (user service)
- **Clipboard**: copyq
- **File Manager**: thunar
- **Wallpaper**: swaybg
- **Color Temperature**: wlsunset
- **Greeter**: lemurs

## Idle and Lock Management

- Config location: [.config/hypr/hypridle.conf](.config/hypr/hypridle.conf)
- hypridle detects the running compositor with `pgrep -x <name>` (not `command -v`)
- Niri monitor power: `niri msg action power-on-monitors` / `power-off-monitors`
- User service: `systemctl --user restart hypridle.service`
- Timeouts: lock after 5 minutes idle, monitors off after 10 minutes
- `loginctl lock-session` runs hyprlock

## Task Management Approach

The repository includes [dotfiles.todo.md](dotfiles.todo.md) to track pending configuration issues and improvements. This file serves as a working checklist:

- Items are added when issues are identified
- Items are **removed entirely** when fixed (not marked as complete)
- The file exists to prevent forgetting tasks, not as a permanent record

## Git Workflow

- Main branch: `main`
- Remote: `git@daevski:daevski/dotfiles-arch.git`
- Commit style: Descriptive messages focusing on the "why" rather than the "what"
- Include context about the specific window manager or component being modified
- Example: "Niri: Fix VS Code window rule to use correct App ID case"

## Common Tasks

### Debugging Window Rules

1. Check actual App ID: `niri msg windows`
2. Verify regex pattern matches (case-sensitive!)
3. Reload config after changes
4. Test with new window instances

### Configuration Changes

Most tasks involve config-only changes captured by git. Changes typically require:
- Reloading the compositor config
- Sometimes a re-login for display manager changes
- Restarting user services for idle/lock/audio

## Notes for Future Sessions

- Always check App IDs before creating window rules
- Niri uses KDL format
- Focus-follows-mouse is enabled in Niri
- Check which compositor is active with `pgrep -x niri` rather than assuming from leftover configs
- Todo items should be removed when complete, not accumulated
- Optional programs are modules in the Obsidian note `arch-modules.md`; the on-machine record is `/var/lib/arch-install/manifest`
