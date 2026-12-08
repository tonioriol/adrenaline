# AGENTS.md — Adrenaline

Other agents work in this checkout and commit straight to `main`. Touch only what your task created
or was asked to change (files, processes, build outputs); leave the rest as found and report
anything unexpected. Never `git stash`, `checkout -- .`, `reset --hard`, `clean` or rebase commits
you didn't write.

## Committing and releasing

- Conventional Commits on `main`: `cog.toml` drives the release from them.
- Every push to `main` runs `.github/workflows/release.yml`; any `feat`/`fix` since the last tag
  ships a signed build to users. Push only when the user asks, after checking `git log
  origin/main..` (the push carries every agent's local commits).

## Building and testing

- `swift test` / `make test` may run concurrently: they share `.build/`, so "waiting for lock" is
  another agent, not a hang. A failure in a file you didn't touch is someone else's work: report it.
- Tests never use the live socket (`~/Library/Application Support/Adrenaline/adrenaline.sock`) or
  the real `UserDefaults` domain: a unique `/tmp` socket and a UUID `suiteName`, as
  `HoldSocketServerTests` and `PreferencesStoreTests` do.
- Build into your own directory: `make app BUILD_DIR=build/<your-task>`, run with `open
  build/<your-task>/Adrenaline.app`.

## `/Applications/Adrenaline.app` is shared, live infrastructure

Other agents' harnesses hold it through the socket during long tasks. `make reinstall` kills it
(dropping every hold, so the Mac can sleep mid-task) and installs whatever the shared tree holds.

- First run `/Applications/Adrenaline.app/Contents/Helpers/adrenaline status`; if `holds` is
  non-empty, tell the user who holds it and let him decide.
- `make reinstall` only when the user asks for an installed build of unreleased work.
- A released version: wait for the Release run, `gh release download` its zip, check with `spctl -a`
  and `xcrun stapler validate`, quit the app, `trash /Applications/Adrenaline.app`, `ditto` the
  release app into `/Applications/`, `open -g` it. Each as its own command (Decode's command check
  refuses `mv` of the bundle, and `trash` chained after `cd`). Not `make reinstall`: its build still
  carries the old version, which Sparkle then offers to "update".
- Leave the privileged helper (`/Library/PrivilegedHelperTools/com.tonioriol.adrenaline.helper`) and
  its LaunchDaemon alone unless your task is about them.
