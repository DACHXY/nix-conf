# AGENTS.md

Dendritic NixOS flake (flake-parts + import-tree): every file under `modules/`
is automatically a module. Eight hosts, one tree.

## Layout

| Path | What it is |
|---|---|
| `modules/nixos/base/` | Fragments of the always-on `nixos.base` bundle (boot, hardware, security, console, time…) |
| `modules/nixos/pc/` | Desktop fragments of `nixos.gui` (niri, umbriel, sound, gaming, i18n…) |
| `modules/nixos/features/` | Opt-in feature bundles (`nixos.<file>`: incus, punktfunk, audio-rtp, matrix-pi-bot…) |
| `modules/generic/` | Fragments of the cross-platform `generic.*` bundles (cli/shells, packages, stylix, ai) |
| `modules/homeManager/` | HM integration + fragments of `homeManager.*` bundles (git, tmux, editors, apps); `skills/` = Pi/Claude skills linked into ~/.pi |
| `modules/darwinModules/` | `darwin.*` bundles (base, laptop, homebrew, swiftbar, ivpn) |
| `modules/nix/` | Nix/nixpkgs plumbing: settings, overlays (stalwart, php), sops-nix, nh |
| `modules/nixosModules/` | Thin bundle **aggregators** (base = generic.base, pc = base+gui, server) |
| `modules/hosts/<name>/` | Per-host config: `dn-workstation`, `dn-cscc` (NVIDIA desktops), `dn-notebook` (nix-darwin Mac), `dn-server`, `dn-cc` (servers), `dn-gcp`, `generic*`; host services under `hosts/<h>/services/` |
| `modules/configurations/` | How hosts are assembled (nixos.nix / darwin.nix) |
| `modules/users/<name>/` | Per-user home-manager config |
| `modules/networking/`, `modules/shells/`, `modules/fonts/`, `modules/languages/` | Domain dirs (VPN/SSH, desktop shells, fonts, toolchains) |
| `modules/options/`, `modules/organizations/`, `modules/config/` | Option definitions; org domain data; static YAML/asset files |
| `patches/` | Local patches applied to inputs |
| `scripts/` | Flake packages |
| `.sops.yaml` | sops-nix secrets (age recipients = host SSH keys) — never commit plaintext secrets |

## Conventions

- VCS is **jj**, not git (both installed; remotes: codeberg + forgejo).
  Commit identity is set per-remote via git includeIf hasconfig — don't override.
- Feature changes go in a new file under the matching bundle directory
  (e.g. `modules/nixos/features/<feature>.nix`) or extend an existing fragment;
  host-specific overrides go in `modules/hosts/<host>/`.
- `_`-prefixed files/dirs (`_minimal.nix`, `_grafana/`, `_remote-identities.nix`)
  are data referenced by path — they register no bundle and are for `import`/`readFile` only.
- After moving files, run `jj st` (or any jj command) BEFORE `nix eval`/
  `./verify.sh` — nix exports the flake from the git index, which only a jj
  snapshot syncs. Stale index entries: `git rm --cached <old-path>`.
- `nixpkgs` is unstable; a pinned `nixpkgs-mesa` input exists only for the
  NVIDIA/EGL black-screen issue (modules/nixos/base/hardware.nix) — don't reuse it casually.
- Secrets: `sops edit <file>`; deployment keys are the hosts' SSH keys.

## Verify

```sh
./verify.sh            # targeted eval of every host (fast, catches eval errors)
nix flake check        # full flake eval (was broken by the old homeManager
                       # standalone check in modules/homeManager/checks.nix,
                       # removed because it duplicated the host evals)
                       # add --no-build to eval without building every check
```

After config changes, deploy with `rebuild` (= `nh os switch . -H "$(hostname)"`)
on the target host. Do not deploy as part of a change unless asked.

## Per-task context

Project skills under Pi memory cover common tasks: stalwart mail pipeline,
Alloy/Loki/Tempo, matrix-pi-bot, umbriel keybinds/window rules, fcitx5,
vpnctl, CVE side-input pinning. Search project memory before spelunking.
