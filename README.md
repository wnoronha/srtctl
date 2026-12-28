# srtctl

Scripts that run commands in `srt` sandboxes, change network rules live, and let an insider ask for more.

- `srt-run` starts and stops sandboxes.
- `srt-net` reads a live sandbox and changes its allowed domains.
- `srt-ask` runs inside a sandbox and asks the outsider for a domain allow.

You need `jq` and `srt` on `PATH`.

## Install

Run `./setup.sh install`. This copies `bin/*` to `~/.local/bin`, creates `~/.config/srt` and `~/.local/state/srt`, seeds the config files without overwriting yours, and installs completion for your shell from `$SHELL`, or override with `--completion bash|zsh|fish|none`.

Other commands:

- `./setup.sh status` shows install state and the live session count. It diffs `bin/` against the installed copies and marks each tool `in sync` or `STALE`.
- `./setup.sh clean --yes` deletes all session data.
- `./setup.sh reset --yes` uninstalls and deletes config and state.

`srt-run` reads `SRT_CONFIG`, which defaults to `~/.config/srt`, and `SRT_STATE`, which defaults to `~/.local/state/srt`. Set them to point at other directories.

## Start a sandbox

```bash
srt-run <profiles> -- <command>
srt-run pi,go,node -- pi
SRT_PROFILES=opencode,rust srt-run -- opencode
```

Profiles are JSON files in `$SRT_CONFIG/profiles`. `srt-run` merges `base.json` with each profile you name and starts one `srt` sandbox. Each sandbox gets an id and a directory in `$SRT_STATE/sessions/<id>` with `current.json`, `meta.json`, `srt.log`, and `ctl.fifo`. The log records `srt -d` output, which includes each blocked domain.

Four example wrappers and `examples/mcp.json` live in `examples/`:

```bash
agy-safe [<profile>] -- <args>        # runs: srt-run "agy,<profile>" -- agy <args>
grok-safe [<profile>] -- <args>       # runs: srt-run "grok,<profile>" -- grok <args>
opencode-safe [<profile>] -- <args>   # runs: srt-run "opencode,<profile>" -- opencode <args>
pi-safe [<profile>] -- <args>         # runs: srt-run "pi,<profile>" -- pi <args>
```

## List and stop sandboxes

```bash
srt-run --list        # same as: srt-net sessions
srt-run --kill <id>   # stop one session; the id is mandatory
srt-run --prune       # delete stale session dirs whose owner process is gone
```

`--kill` sends TERM to the owner process. The owner trap then deletes the session dir. If the owner died without cleanup, use `--prune`.

## Read a live sandbox

```bash
srt-net sessions          # <id>  [profiles]  -- <command>, one line per sandbox
srt-net status [<id>]     # profiles, command, start time, pid, then domains
srt-net log [<id>] [-n N] # tail the debug log; grep it for "denying|blocked"
```

`srt-net status` with no id uses the single live session. It errors when more than one runs. Pass `--session <id>` anywhere in place of the positional id.

## Change network rules live

```bash
srt-net --session <id> allow example.com
srt-net --session <id> deny example.com
srt-net --session <id> unallow example.com
srt-net --session <id> undeny example.com
```

Each command rewrites `current.json` and pushes the new config into the sandbox through `ctl.fifo`. Verify with `srt-net status <id>`.

## Ask for permissions from inside

From inside the sandbox the agent cannot edit policy. It writes a request file instead:

```bash
srt-ask allow registry.example.org --reason "need package tarball"
srt-ask status req-xxxxxxxx   # pending | approved | rejected
```

From outside, one human reviews the queue. Every file in the inbox is untrusted until checked here:

```bash
srt-net --session <id> requests            # pending list with age and reason
srt-net --session <id> approve <req-id> --reason "ok for this task"
srt-net --session <id> reject <req-id> --reason "too broad, use repo mirror"
```

Approve adds the domain through the same update path as `allow`. Both decisions land in `$SESSION_DIR/requests/audit.log` and in `$SANDBOX_TMPDIR/requests/decided/<req-id>.json` so the insider can poll. Pending caps at 32 files and 4 KB each and expires after 24 hours. Re-approving an id is a no-op.

## Shell completion

`completions/` holds one file per shell. Each completes subcommands, flags, profile names, and live session ids.

- bash: source `completions/bash` from `~/.bashrc`, or copy it to `~/.local/share/bash-completion/completions/`.
- zsh: place `completions/zsh` in a `$fpath` dir as `_srtctl`, or source it from `~/.zshrc`.
- fish: copy `completions/fish` to `~/.config/fish/completions/` as `srtctl.fish`.

## Test the sandbox

From inside a sandbox:

```bash
curl -sS -m 10 -o /dev/null -w "%{http_code}\n" https://example.com  # expect 000 + 403
curl -sS -m 15 -o /dev/null -w "%{http_code}\n" https://github.com   # expect 200
```

From outside, confirm the block landed in the log:

```bash
srt-net log <id> | grep -E "denying|blocked"
```

## Reference

`srt-run` flags: `--list`, `--kill <id>`, `--prune`, `--help`. Anything else in first position is a profile list. Set `SRT_DEBUG=0` to disable `-d` and leave `stderr` attached to the terminal. `grok-safe` sets `SRT_DEBUG=0` because `grok` draws its TUI on `stderr`.

`srt-net` commands: `sessions`, `status [<id>]`, `list`, `log [<id>] [-n N]`, `allow|deny|unallow|undeny <domain>`, `requests [req-id]`, `approve|reject <req-id>`, `--help`. `--session <id>` works before or after the command. `SRT_SESSION` sets the default session.

Session directory layout under `$SRT_STATE/sessions/<id>/`: `current.json` holds the merged `srt` config, `meta.json` holds profiles, command, pid, start time, tmpdir, and requestDir, `srt.log` holds `srt -d` output, `ctl.fifo` carries live config updates, and `requests/audit.log` records approve and reject decisions.

Config layout under `$SRT_CONFIG/`: `base.json` plus `profiles/*.json`. `srt-run` recursively merges `base.json` with each named profile. It merges object keys, unions arrays, and takes the last non-null scalar.
