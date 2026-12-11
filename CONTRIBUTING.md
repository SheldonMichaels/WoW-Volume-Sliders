# Contributing

To report a bug or suggest a feature, search the [project issues](https://github.com/SheldonMichaels/WoW-Volume-Sliders/issues) for an existing report. If you open a bug report, include your WoW client (Retail or Forever), addon version, steps to reproduce, and what you expected to happen. For security-sensitive reports, follow the [security policy](SECURITY.md).

## Development Setup

1. Install Lua 5.1 and Luarocks.
2. Install tooling:
   - `luarocks install busted`
   - `luarocks install luacheck`
   - `luarocks install luacov` (for coverage runs)
3. Run local validation:
   - `luacheck VolumeSliders spec`
   - `busted . --verbose`

## Branch and PR Workflow

- If you lack write access, fork the repository and clone your fork. In that clone, `origin` points to your fork. Add the original repository with `git remote add upstream https://github.com/SheldonMichaels/WoW-Volume-Sliders.git`, run `git fetch upstream`, then create your branch with `git switch --no-track -c dev/my-change upstream/master`. In a direct clone of the original repository, fetch and branch from `origin/master`.
- Keep PRs focused and reviewable (one theme per PR).
- Include regression tests for any bug fix.
- Update relevant docs in the same PR when contracts change.
- Push the branch to `origin` and open a pull request against `SheldonMichaels/WoW-Volume-Sliders` on `master`. Link any related issue, describe the change, and report automated checks and in-game testing separately. The maintainer handles the merge.

## Required Quality Checks

Every PR should pass:

- `luacheck` on `VolumeSliders` and `spec`
- full `busted` test suite
- CI coverage gate (80% line coverage)

## Migration and Schema Changes

If you change saved variable structure:

1. Add/adjust migration logic in `VolumeSliders/Init.lua`.
2. Add tests covering old and new schema paths.
3. Update `docs/DATA_SCHEMA.md`.
4. Call out migration impact in the PR description.

## Testing Guidance

- Prefer behavior tests against real module handlers.
- Do not copy production logic into test files.
- Extend `spec/setup.lua` when new WoW APIs are used.
- Tests use mocked WoW APIs; passing them does not establish in-game compatibility. See [testing limits](docs/TESTING_INFRA.md) and the [in-game checklist](docs/IN_GAME_TESTING.md).

## Editor Setup

Run validation commands from the repository root with Lua 5.1 tooling on `PATH`. WoW API annotations are optional editor support. If you use them, set `Lua.workspace.library` to your annotation directory in your local workspace settings. Busted and Luacheck use the setup above.

## Documentation References

- `docs/ARCHITECTURE.md`
- `docs/DATA_SCHEMA.md`
- `docs/PRESET_BEHAVIOR.md`
- `docs/TESTING_INFRA.md`
- `docs/CI_AND_RELEASE.md`

## AI-Assisted Development

Open the cloned repository in your coding assistant. If your tool doesn’t discover project instructions automatically, point it to the [agent guide](AGENTS.md).

- All three use the shared [agent guide](AGENTS.md). Claude Code loads it through [CLAUDE.md](CLAUDE.md).
- Antigravity and Codex discover the shared [WoW API discovery](.agents/skills/wow-api-discovery/SKILL.md) and [WoW validation](.agents/skills/wow-validation/SKILL.md) skills. Claude Code can run them as `/wow-api-discovery` and `/wow-validation`.
- The optional `wow-api-mcp` server and personal overrides stay local. See [.gitignore](.gitignore) for the ignored paths. In Codex, a local `AGENTS.override.md` replaces `AGENTS.md` at that level, so point it to the shared guide if you use one.

To check discovery after a tool upgrade, start a fresh session at the repository root. Look for both WoW skills in the skill list and ask “Who can merge a pull request here, and what does a passing Busted run establish?” Expect the human maintainer and a distinction between mocked behavior and live WoW compatibility.
