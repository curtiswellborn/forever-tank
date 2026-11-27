# AGENTS.md: ForeverTank

Guide for coding agents (and humans) working on this repo. Read it before making changes. The product decisions below are settled; build to them rather than re-asking.

## What this is
ForeverTank is an open-source (GPL-3.0) tank-utility addon for **World of Warcraft: Forever**: threat bars, a pull timer and an auto-marker.
- Repo: https://github.com/curtiswellborn/forever-tank
- The addon folder must be named `ForeverTank` to match `ForeverTank.toc`. The repo name doesn't matter.
- If a `CLAUDE.local.md` or similar private notes file exists on your machine, read it too. Never commit it.

## Hard rules
- **Write everything from scratch.** Other addons and UI packs may be read only to learn how a game API behaves. Never copy, port or imitate their code. Some UI packs are proprietary and forbid reuse outright.
- **Use git only, never svn**, including for fetching libraries.
- **The repo is public.** Tracked files, commit messages and PR text must not contain:
  - personal details (names, emails, game characters, or folder paths from anyone's machine; describe locations generically, e.g. "the game's AddOns folder")
  - issue-tracker links, site names or ticket keys
  - private notes or handoff documents
  Check the staged diff for these before every commit.
- **Commits:** short, plain, descriptive messages (e.g. `Add threat data engine`). No ticket keys and no AI attribution lines (`Co-Authored-By: Claude`, "Generated with ..."). Commit and push only when the maintainer asks.
- **Writing style for docs and UI text:** plain and short. No em dashes or en dashes; use commas, colons, parentheses or separate sentences, and write ranges as `3-60`.

## Platform facts (WoW Forever client)
- **TOC Interface:** `16001`.
- **Project detection:** `WOW_PROJECT_ID == (WOW_PROJECT_CAMELOT or 18)`; Forever is project 18. `FT.isForever` holds it.
- **Pull countdown:** `C_PartyInfo.DoCountdown(seconds)` works on Forever; `0` cancels. It needs group lead or assist; the tank in a dungeon-finder group is exempt. Unverified: whether a solo countdown displays.
- **Threat:** `UnitDetailedThreatSituation(unit, mob)` exists. Classic-style clients return raw threat values scaled by 100.
- **Combat lockdown:**
  - Secure frames can't be changed in combat: `SetAttribute`, `SetPoint`, `Show`/`Hide`, `SetScale`.
  - Click-to-target must use `SecureUnitButtonTemplate` with `type1 = "target"` and a `unit` attribute (e.g. `nameplate3`).
  - Make layout changes out of combat, or queue them until `PLAYER_REGEN_ENABLED`. `PLAYER_REGEN_DISABLED` handlers run just before lockdown starts.
- **Raid markers:** `SetRaidTarget` is not protected. In a raid it needs lead or assist; in a party anyone can use it.
- **Addon list icon:** `## IconTexture` in the .toc works on Forever.

## Feature decisions

### Threat bars
- One stacked bar per mob in combat with the player or group, showing the mob name, a live rank (#1, #2, ...) that follows the sort order, the player's threat %, and the lead or deficit against the next-highest member (e.g. `+35%` / `-10%`).
- Colours: green when the player holds aggro with a solid lead; yellow when the lead is below `warnThreshold` (default 20%); red when someone else has aggro, with their name in class colour so the tank knows whom to rescue.
- Left-click targets the mob.
- **In-combat behavior** (`threat.combatMode`):
  - `clickable` (default): bars keep their slot during combat, new mobs take an empty slot, values and colours update live, and clicking works.
  - `livesort`: bars re-sort continuously; clicking works only out of combat, with a small hint in combat.
- **Sort order** (`threat.sortOrder`): `lowestFirst` (default, the mob closest to being lost on top; mobs held by someone else count as lowest) or `highestFirst`.
- Data sources: nameplates, target, focus, mouseover and group members' targets. Threat is read for the player, party/raid members and pets.
- Optional aggro alert (flash and sound when a group member takes a mob), off by default.

### Pull timer
- Buttons for 5, 10, 15 and 20 seconds, plus Custom (saved, 3-60 seconds, right-click to set) and Cancel.
- `/ft pull N`; with no number it uses the custom time; `0` or `cancel` stops it. Same code path and permission checks as the buttons.
- Clear chat error when the player lacks permission; times under 3 seconds are rejected.

### Auto-marker
- On by default. Marks the player's own target, only while the player is in combat; retargeting before the pull never marks.
- Marker is selectable, default Skull (8).
- **Mode** (`autoMark.mode`): `whenFree` (default, mark only if no living hostile mob carries the marker, so taunt-swaps don't move it) or `follow` (the marker follows every new target in combat).
- Skips friendly units, players, dead units, critters and trivial mobs, and targets that already carry a different marker. Never spams errors when marking isn't allowed.

### Look and feel
Bar texture and font are selectable. LibSharedMedia-3.0 is an optional dependency: when another addon has loaded it, its media shows up in the pickers. Built-in Blizzard media is always available.

## Code layout
| Path | Purpose |
|---|---|
| `ForeverTank.toc` | Interface, SavedVariables (`ForeverTankDB`), file load order |
| `embeds.xml` | loads Ace3 from `Libs/Ace3/` |
| `Core/Core.lua` | AceAddon `FT` (also `_G.ForeverTank`), AceDB defaults (`FT.defaults`), `FT.version`, `/ft` commands, `FT:SetFeatureEnabled`, `FT:ApplySettings` |
| `Core/Media.lua` | `FT.Media`: built-in textures and fonts plus optional LibSharedMedia |
| `Core/Launcher.lua` | addon compartment entry (globals named in the .toc) and minimap button via LibDataBroker + LibDBIcon when another addon has loaded them (not embedded: the official LibDBIcon is svn-only) |
| `Modules/Threat/Engine.lua` | threat data engine (module `Threat`) |
| `Modules/Threat/Bars.lua` | threat bars UI (child module `Threat.Bars`) |
| `Modules/PullTimer/PullTimer.lua` | pull panel, `/ft pull`, permission checks |
| `Modules/AutoMark/AutoMark.lua` | auto-marker |
| `Config/Options.lua` | AceConfig settings (`FT:OpenConfig()`) and AceDBOptions profiles |
| `media/` | logo and banner sources (not packaged) and `icon64.tga` (addon list icon) |
| `scripts/fetch-libs.ps1`, `scripts/fetch-libs.sh` | dev-only git fetch of Ace3 into `Libs/Ace3` |
| `.github/workflows/release.yml` | version tag -> BigWigs packager -> GitHub Release zip |

- **Adding a feature:** a folder under `Modules/` with an AceAddon module, a `profile.<section>` in `FT.defaults`, an entry in `FT.features`, a tab in `Config/Options.lua`, and its files in the .toc.
- Each module implements `ApplySettings()`; the settings panel calls `FT:ApplySettings()` after every change.
- **Threat engine API:** `Threat:GetMobs()` returns the sorted mob list; the AceEvent message `Threat.MESSAGE` fires `(msg, mobs, listChanged)` on every change. Mob fields are documented at the top of `Engine.lua`. `/ft threat [watch]` prints them in game.
- **Threat bar clicks:** secure buttons can't be re-pointed in combat, so bar slots are bound out of combat to nearby hostile nameplates and re-bound at the pull with engaged mobs first. A non-secure display bar on top swallows the click whenever its mob isn't the unit the secure button would target, and shows a grey "x". Mobs that join mid-fight without a bound nameplate are display-only until combat ends.

## Dev loop
1. Clone, then fetch libraries: `pwsh -File scripts/fetch-libs.ps1` (Windows) or `sh scripts/fetch-libs.sh` (Mac/Linux). `Libs/` is git-ignored.
2. Link the repo into `World of Warcraft/_forever_/Interface/AddOns/ForeverTank` (junction on Windows, symlink on Mac). Edits are live after `/reload`.
3. Adding or removing files in the .toc needs a full game restart.
4. There is no automated test harness. Verify in game: `/ft`, `/reload`, and BugSack/BugGrabber for Lua errors. Tell the maintainer exactly what to test.

## Releases and versioning
- SemVer tags: `vMAJOR.MINOR.PATCH`, with `-alpha.N` / `-beta.N` for test builds. Stay on `0.0.x` / `0.x` until the maintainer declares a public release (`v1.0.0`).
- Pushing a tag runs `.github/workflows/release.yml`: the BigWigs packager fetches the `.pkgmeta` externals, replaces `@project-version@` in the .toc, and publishes `ForeverTank-<tag>-forever.zip` on GitHub Releases.
- Players install by unzipping that release into their AddOns folder (see README). No custom installers.
- In a dev checkout the version shows as `dev`.
