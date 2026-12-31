# AGENTS.md: ForeverTank

Guide for coding agents (and humans) working on this repo. Read it before making changes. The product decisions below are settled; build to them rather than re-asking.

## What this is
ForeverTank is an open-source (GPL-3.0) tank-utility addon for **World of Warcraft: Forever**: threat bars, a pull timer, a raid plan (tank assignments and a shared note), a class-aware tank checklist with a consumables box, and an auto-marker.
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
- **Docs follow features:** every new feature or change in behavior updates the README feature list and this file (feature decisions, platform facts, code layout) in the same change.
- **Keep it light:** many players run slower machines. No `OnUpdate` work or tickers faster than needed (twice a second is plenty for timers), throttle chatty events (`UNIT_AURA`, `GROUP_ROSTER_UPDATE`) instead of reacting to each one, run tickers only while their frame is shown, and avoid building tables or strings in code that runs every tick. Measure with `/ft perf` (memory, and CPU time per frame where the client reports it) before and after adding anything that runs often.
- **Writing style for docs and UI text:** plain and short. No em dashes or en dashes; use commas, colons, parentheses or separate sentences, and write ranges as `3-60`.

## Platform facts (WoW Forever client)
- **TOC Interface:** `16001`.
- **Project detection:** `WOW_PROJECT_ID == (WOW_PROJECT_CAMELOT or 18)`; Forever is project 18. `FT.isForever` holds it.
- **Pull countdown:** `C_PartyInfo.DoCountdown(seconds)` works on Forever; `0` cancels. It needs group lead or assist; the tank in a dungeon-finder group is exempt. Unverified: whether a solo countdown displays.
- **Secret values:** Forever runs the modern client. In combat many API results are "secret": addon code may store them and pass them to widgets (`FontString:SetText`, `StatusBar:SetValue`), but a boolean test, comparison or maths on one raises an error. A `~= nil` check is allowed. Check with `issecretvalue(v)` before using a value in logic.
- **Threat:** every value from `UnitDetailedThreatSituation(unit, mob)` is secret in combat on Forever, so exact threat, lead and rank can't be computed. `UnitThreatSituation(unit, mob)` gives a plain 0-3 status (2 or 3 = that unit has aggro) and is what the engine decides with. Creature GUIDs from nameplates are plain in the open world. Classic-style clients return raw threat values scaled by 100.
- **Combat lockdown:**
  - Secure frames can't be changed in combat: `SetAttribute`, `SetPoint`, `Show`/`Hide`, `SetScale`.
  - Click-to-target uses `SecureActionButtonTemplate` with `useOnKeyDown = false` and `RegisterForClicks("AnyUp", "AnyDown")`. Register both: the secure handler acts on only one of them, and registering one side alone can leave the click doing nothing.
  - Forever ignores targeting by nameplate token: `TargetUnit("nameplate1")`, a `type1 = "target"` button with `unit = "nameplate1"`, and even a player's own `/target nameplate1` macro do nothing. So on Forever the buttons use `type1 = "macro"` with `macrotext1 = "/targetexact Name"`. With several mobs of the same name the game picks which one. Other clients use `type1 = "target"` with `unit`/`unit1`.
  - A frame anchored (`SetPoint`/`SetAllPoints`) to a protected frame becomes protected too, so calls like `EnableMouse` on it are blocked in combat. Anchor plain frames that must change in combat to something unprotected.
  - Make layout changes out of combat, or queue them until `PLAYER_REGEN_ENABLED`. `PLAYER_REGEN_DISABLED` handlers run just before lockdown starts.
- **Casting from addon frames:** spells can only be cast by a click or key press on a `SecureActionButtonTemplate` button (`type1 = "spell"`, `spell1 = name`; a spell name without a rank casts the highest rank). `/cancelaura` works in a secure macro. Key bindings to such a button go in `Bindings.xml` as `CLICK ButtonName:LeftButton`.
- **Auras:** read with `C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")`. While `C_Secrets.ShouldAurasBeSecret()` is true (in combat on Forever), that call raises an error for addon code ("Auras cannot be accessed when secret") instead of returning hidden values: ask first, and `pcall` the read as a backstop. So the tank checklist caches auras while they're readable and counts down. Paladin auras, warrior stances and druid forms are shapeshift forms (`GetShapeshiftFormInfo`). Unverified: exactly which aura fields are hidden in combat (`/ft ready probe` shows it).
- **Items:**
  - **Using an item:** a secure button with `type1 = "item"`, `item1 = "item:<id>"`.
  - **Buff names:** a flask's or elixir's buff carries the name of its use spell (`C_Item.GetItemSpell`). Food gives "Well Fed" (spell 19705).
  - **Item data:** names and spells arrive after login, so request them (`C_Item.RequestLoadItemDataByID`) and rebuild on `ITEM_DATA_LOAD_RESULT`.
  - **Hidden in combat:** item cooldowns are hidden while `C_Secrets.ShouldCooldownsBeSecret()` is true, so ask first. Unverified: whether `GetWeaponEnchantInfo` is hidden in combat; it's read inside `pcall`.
- **Raid markers:** on Forever, addon code may not call `SetRaidTarget`: it raises `ADDON_ACTION_FORBIDDEN`, and a forbidden call can break other secure actions (such as using bag items) until a reload. The auto-marker therefore never calls it on Forever. On other clients it isn't protected; in a raid it needs lead or assist, in a party anyone can use it. `GetRaidTargetIndex(unit)` is secret in combat: only a `~= nil` check works, so the auto-marker remembers the GUID it marked.
- **Addon messages and chat:** blocked during chat lockdown (boss encounters). Check `C_ChatInfo.InChatMessagingLockdown()` before sending and queue sends until it ends.
- **Instances:** creature GUIDs can be secret in dungeons and raids. The threat engine then keys a mob by its nameplate (`plate:nameplateN`) or boss frame (`boss:bossN`); see `Threat:KeyFor`. A nameplate also disappears when it leaves the screen, e.g. a tall mob under a low ceiling. So when a plate-keyed mob loses its plate in combat, its record moves to a `lost:N` key and keeps its last values until it goes stale. It is picked up again when a nameplate with the same name appears, or any nameplate if names are hidden and only one mob is lost. Its bar keeps its slot (`mob.prevKey`). Nameplates also vanish beyond nameplate range (about 20 yards) and behind the camera, so a mob chasing a healer often goes lost: while lost, it is still updated live from any unit that shows it without a plate (your target, focus, mouseover, group members' targets), matched by the same name rule (`LostKeyFor`). A mob no unit shows (`visible == false`) is drawn grey with "out of view", so its last colour isn't mistaken for the current one.
- **Combat log:** addons may not register `COMBAT_LOG_EVENT_UNFILTERED` on Forever. The attempt raises `ADDON_ACTION_FORBIDDEN`, which `pcall` can't catch.
- **Addon list icon:** `## IconTexture` in the .toc works on Forever.

## Feature decisions

### Threat bars
- One stacked bar per mob in combat with the player or group, showing the mob name, a live rank (#1, #2, ...) that follows the sort order, the player's threat %, and the lead or deficit against the next-highest member (e.g. `+35%` / `-10%`).
- Colours: green when the player holds aggro with a solid lead; yellow when the lead is below `warnThreshold` (default 20%); red when someone else has aggro, with their name in class colour so the tank knows whom to rescue.
- When the game hides exact threat (see Secret values), the bars fall back to the threat status: green = tanking securely, yellow = tanking but someone is at or above your threat, red = lost. The % is shown through the widget only, and the lead and `warnThreshold` don't apply.
- **Other tanks** (always on, no setting): a group member is a tank if they picked the Tank role or the raid leader made them Main Tank. A mob another tank holds is blue with their name, sorts below the player's own mobs and never triggers the aggro alert. A mob nobody in the group holds (e.g. another raid at a world boss) gets a neutral colour with the mob's target name, no alert. Without roles or Main Tank assignments, other players count as non-tanks.
- Left-click targets the mob. On Forever it targets by name (see Combat lockdown), so in a pack of same-name mobs it may pick another one of that name.
- **In-combat behavior** (`threat.combatMode`):
  - `clickable` (default): bars keep their slot during combat, new mobs take an empty slot, values and colours update live, and clicking works.
  - `livesort`: bars re-sort continuously; clicking works only out of combat, with a small hint in combat.
- **Sort order** (`threat.sortOrder`): `lowestFirst` (default, the mob closest to being lost on top; mobs held by someone else count as lowest) or `highestFirst`.
- Data sources: nameplates, target, focus, mouseover and group members' targets. Threat is read for the player, party/raid members and pets.
- Optional aggro alert (flash and sound when a group member takes a mob), off by default.

### Threat table
- Child module `Threat.Table` (`Modules/Threat/Table.lua`), window `ForeverTankThreatTable`, `/ft table`, settings in `threat.table` (shown, locked, position, width, `growUp`, `maxOthers` default 5). It grows down by default (top edge fixed) or up (bottom edge fixed): `SavePosition` always pins it by that corner, since the game anchors a dragged frame by its nearest point. A plain frame, so it can change in combat; its 0.5 s ticker runs only while it's shown, plus `PLAYER_TARGET_CHANGED`. The roster is rebuilt lazily after `GROUP_ROSTER_UPDATE`.
- Shows the target's threat for the player, group tanks (Tank role or Main Tank, `Threat.IsTank`) and anyone above the tank, not the whole group. Order: whoever has aggro (green if a tank, red if not), tanks (blue), then players with `UnitThreatSituation` status 1 (red). Bars and % come from `UnitDetailedThreatSituation` through widgets only, since they're secret in combat.
- When every value is plain (out of combat, other clients) the rest of the group is ranked by threat and the top `maxOthers` show; in combat only status 1 players can be told apart, and "Nobody above the tank." shows when there are none.

### Pull timer
- Buttons for 5, 10, 15 and 20 seconds, plus Custom (saved, 3-60 seconds, right-click to set) and Cancel.
- `/ft pull N`; with no number it uses the custom time; `0` or `cancel` stops it. Same code path and permission checks as the buttons.
- Clear chat error when the player lacks permission; times under 3 seconds are rejected.

### Auto-marker
- On by default. Marks the player's own target, only while the player is in combat; retargeting before the pull never marks.
- Marker is selectable, default Skull (8).
- **Mode** (`autoMark.mode`): `whenFree` (default, mark only if no living hostile mob carries the marker, so taunt-swaps don't move it) or `follow` (the marker follows every new target in combat). In combat on Forever `whenFree` can only recognise the mob ForeverTank marked itself; a marker someone else placed mid-fight isn't seen.
- Skips friendly units, players, dead units, critters and trivial mobs, and targets that already carry a different marker. Never spams errors when marking isn't allowed.

### Raid plan
- Up to 8 tank assignments (raid marker 1-8 or a label: Boss, Adds, Kite, then a tank name) and a free-text note (1000 characters).
- Only the group leader or an assist can edit, send or post it; solo players can draft one.
- Shared over AceComm (prefix `ForeverTank`, messages `PLAN` and `REQ`). A plan is accepted only from the leader or an assist and only if its revision is newer. Joining a group or a `/reload` in one asks for the current plan. Requests are answered at most once every 5 seconds, so a forming raid gets one send instead of dozens.
- Sends made during chat lockdown are queued until it ends.
- Viewer window (`/ft plan`, alias `/ft note`): a plain frame that can stay open during the fight, highlights rows naming the player, opens when a new plan arrives, and optionally at the pull.
- Post to chat sends the plan to party or raid chat (`{rt8} Skull: Name`) for players without the addon.
- Text from other players is shown literally (`|` escaped).

### Tank checklist
- Module `Ready`, feature key `ready`. Only the logged-in class's checks exist: each file in `Modules/Ready/Classes/` returns early for other classes. Non-tank classes get nothing. Tank classes: Warrior, Paladin, Druid.
- One icon per check, each a secure button that casts its fix (set out of combat only). States: up, covered by someone else (blue), running out (yellow), missing (red, bounces), to remove (red, bounces), not needed now (faded).
- Checks: every tank: Blessing of Salvation on you (click removes it). Paladin: Righteous Fury, aura, seal in combat (Seal of Fury is Forever only), Holy Shield in combat, a blessing on you. Warrior: Defensive Stance, Battle Shout, shield. Druid: Bear Form, Mark of the Wild, Thorns.
- **Overlap with other players:** a buff of the same kind from someone else counts (blue, with their name) until it runs low, then the icon asks for yours. Paladin auras don't stack: if another paladin runs your first-choice aura, the icon suggests the next one on your list (`ready.paladin.aura1-3`). The icon's spell only changes out of combat.
- Stance and form are asked for only in combat unless `formOutOfCombat` is on. Seals only in combat.
- **Alerts** (`ready.alerts`, one level for both boxes): `off` (colour only), `subtle` (default, bounce), `noisy` (adds the raid-warning sound when something goes missing or must be removed, and a glow when something goes missing, must be removed or starts running out), `extreme` (adds a big icon in the middle of the screen that fades out, frame `ForeverTankAlertFlash`, placed with the "Place the flash" button and saved in `ready.flashPosition`). Sound, glow and flash fire once per change and only in combat, from the existing update, with no extra timer. Older `bounce` and `sound` switches are migrated once (sound on = noisy, bounce off = off).
- **Seals:** one icon (`ready.paladin.seal` is the main seal). Any seal of yours counts as up, and the icon shows the active one, also in combat (`info.icon`). With none up in combat it goes red and shows the main seal, which is what the click always casts. Right-click (out of combat) picks another known main seal. Judgement doesn't use up the seal on Forever. Judgement debuffs on the target aren't tracked: auras are hidden in combat and the combat log is blocked, so it would be a guess.
- **Righteous Fury:** left-click casts it, right-click removes it (`type2 = "macro"` with `/cancelaura`, so it's set to work in combat too). `OnRemove` drops it from the cache and redraws the icon at once. Unverified: `/cancelaura` from the icon in combat on Forever.
- **Aura and blessing:** right-click works the same way (out of combat, known spells only). A picked aura becomes `aura1` and trades places with the old one if it was `aura2` or `aura3`. A picked blessing is what the click casts; any blessing on you still counts as up. Hovering either icon lists every paladin aura or blessing on you (Salvation too) with its caster, and the time left on blessings (`Notes`, built on hover). In combat it's the last readable list, and says so. Menus open upward with `ready.menuUp`.
- **Talent groups** (`ready.talents.primary` / `.secondary`, for both boxes): `auto` (default: a tank spec shows the checklist and tank consumables, any other spec is the off-spec), `show` (always the tank spec), `offspec` (always the off-spec, for a druid's cat set) or `hide` (both boxes). `Ready:SpecRole()` gives `tank` or `offspec`, `Ready:TalentsAllow()` whether the checklist shows. The active group comes from `GetActiveTalentGroup`. A tank spec is told by a talent only tanks take (`TANK_TALENT` in `Ready.lua`: paladin Holy Shield, warrior Shield Slam); below level 40, and for druids (Feral is both bear and cat), every spec counts. A swap fires `SPELLS_CHANGED` (plus `ACTIVE_TALENT_GROUP_CHANGED` where the client has it), which re-checks visibility after combat. `/ft ready probe` prints the group and the result. Unverified: which talent group API Forever has.
- Show when: always (default), only in a group, or only with the Tank role or Main Tank. Key bindings: `ForeverTankReady1-8`. `/ft ready` toggles it, `/ft ready probe` prints what the game shows for your buffs.

### Consumables
- Part of the `Ready` module, in its own movable box ("Consumables", frame `ForeverTankConsumablesFrame`). It is first placed under the checklist and shown with `/ft cons`. Settings live in `ready.consumables`, with their own tab. Tank classes only.
- Slots:
  - food: any Well Fed buff counts;
  - flask: only the chosen one counts as up. Another flask from the list (flasks don't stack) shows its timer with the orange mark and a tooltip naming it, and the click drinks yours to replace it;
  - three elixirs (the third is Elixir of Holy Power for paladins, since it stacks with Greater Arcane Elixir, and Juju Power for warriors and druids): only the chosen one counts;
  - potion: shows its cooldown, never nags;
  - weapon oil or stone: main hand. Druids get a weightstone, since stones raise feral damage on Forever.
- **Defaults:** each slot defaults to a pick for the class (`default` in `Modules/Ready/Consumables.lua`, with IDs taken from Forever's own item data). `ready.consumables.slots` stores only what the player changed: another item from the list, or any typed item name or ID. So a profile reset or the tab's Reset to defaults always brings the class picks back.
- **Off-spec set:** each slot has a `tank` and an `offspec` default (Ret, Fury or Arms, cat picks from the class guides; the third elixir there is Juju Might for warriors and druids). Choices for the off-spec are saved in `ready.consumables.osSlots`. In the off-spec the checklist hides and the consumables box stays with the off-spec items, unless `ready.consumables.offspec` is off. The set is applied on rebuild (`ApplyRole`) and re-checked on every layout (`Ready:CheckConsumableRole`), so a talent swap switches it out of combat. The settings tab's "Items for" picker edits either set; it starts on the active one.
- **Icons:** each shows the item you should have, whether you carry it or not. The tooltip title is `Slot: Item`, and the icon shows the buff's time left (or the potion cooldown) and the bag count.
- **Weaker versions** (`FAMILIES` in `Consumables.lua`, best first, e.g. Elixir of Greater Defense > Elixir of Defense > Elixir of Lesser Defense) count with an orange corner mark (and an orange border when nothing else colours it). The mark shows when the buff on you is from a weaker version, or when only a weaker version is in your bags; the click then uses the best one you carry. Food can't be told apart: every food gives "Well Fed", so it's only judged by what's in your bags.
- **Click:** an icon is clickable only while you carry the item (it's re-bound when a count goes from 0 to some, after combat if needed). The click uses the item (`type1 = "item"`); the weapon slot runs a `/use item:<id>` + `/use 16` macro.
- **Right-click** (out of combat) opens a menu of items in your bags that fit the slot, plus "Back to the default" and a link to the settings. Picking one saves it like the settings tab does. An item fits when it's on the slot's list or in the same family, or when the game files it as that kind of consumable (item class Consumable, subclass potion 1, elixir 2, flask 3, food 5 minus drinks, item enhancement 6). On Forever the subclass match missed a Heavy Weightstone, so keep `FAMILIES` complete (every rank, Forever IDs) rather than relying on it; `/ft ready probe` prints how the game files each slot's item. The menu (shared with the checklist icons: `Ready:ShowMenu` in `ReadyUI.lua`) is anchored to the screen, not the icon, so it never becomes protected. It opens below the icon by default; the Consumables setting "Right-click menu opens" (`menuUp`) opens it above, for a box at the bottom of the screen. A check opts in with `OnRightClick` and `rightClickText`; the right button casts nothing there, since only `type1` is set.
- **States:**
  - Missing, with the item in your bags: red and bouncing, only where `nagWhere` allows (`raid` by default, `instance`, `always`). Elsewhere it's faded.
  - Missing, and none in your bags: red border, no bounce.
  - Food is never asked for in combat.
- **Hidden data:** potion cooldowns and the weapon enchant are cached while readable and restarted on the player's own use (`UNIT_SPELLCAST_SUCCEEDED`), like auras. Bag counts update on `BAG_UPDATE_DELAYED`, not per tick.
- Key bindings: `ForeverTankConsumable1-7`.

### Enchant check
- `Modules/Ready/Enchants.lua`, the last icon in the consumables box (no click action, no key binding). Settings in `ready.enchants` (`shown`, `ignore`), on the Consumables tab.
- State `unenchanted`: red border, no bounce, no sound, everywhere (not tied to `nagWhere`). The tooltip lists the slots, each with its recommended enchant (`check.Notes`, built on hover). Any enchant counts.
- Slots: head, neck, shoulders (skipped when the set has no pick: Ret), cloak, chest, bracers, gloves, legs, boots, main hand, and the off hand when it holds a shield or a weapon. Neck enchants are new in Forever.
- **Recommendations** (`PICKS` in `Enchants.lua`): the class guides' first pick per slot. One exception: the defensive paladin head and legs use Lesser Arcanum of Constitution, since 150 health beats the guide's 8 Stamina. Arcanum of Protection (1% dodge) is under "Also good" for paladin and warrior tanks. Tank specs have a `defensive` (default) and an `offensive` set (`ready.enchants.style`), the off-spec has one (Ret, Fury or Arms, cat); the active set follows `Ready:ConsumableRole()`. Advice only: another enchant is never marked as wrong, because the enchant IDs on gear aren't mapped to these spells and items.
- **Gear tooltip** (`ready.enchants.tooltip`, on by default): a "ForeverTank" heading, a "Recommended enchant" line and, where the guides list alternatives (`also` in `PICKS`), an "Also good" line on items you wear, whether enchanted or not, through a hook on `GameTooltip:SetInventoryItem` only, out of combat. Unverified: whether the line stays when the game refreshes the tooltip.
- The enchant ID is the second number in `GetInventoryItemLink`. Gear is read only out of combat and only after `PLAYER_EQUIPMENT_CHANGED`, `UNIT_INVENTORY_CHANGED` or a settings change: events set a flag and the next update reads once. Unverified: whether head, leg and neck enchants show up in the link on Forever (`/ft ready probe` prints the IDs).

### Look and feel
Settings tab "Threat" has three labelled parts: "Both windows" (appearance), "Mob threat window" (the bars) and "Target threat window" (the table). Name the window in every new threat setting or message.

Bar texture, font and font size are selectable, and apply to both the threat bars and the threat table (whose rows grow with the font size). LibSharedMedia-3.0 is an optional dependency: when another addon has loaded it, its media shows up in the pickers. Built-in Blizzard media is always available.

## Code layout
| Path | Purpose |
|---|---|
| `ForeverTank.toc` | Interface, SavedVariables (`ForeverTankDB`), file load order |
| `embeds.xml` | loads Ace3 from `Libs/Ace3/` (including AceComm and AceSerializer for the raid plan) |
| `Core/Core.lua` | AceAddon `FT` (also `_G.ForeverTank`), AceDB defaults (`FT.defaults`; the raid plan itself is in `char.plan`), `FT.version`, `FT.title`, `/ft` commands, `FT:SetFeatureEnabled`, `FT:ApplySettings` |
| `Core/Style.lua` | `FT.Style`: shared window look (dark panel, title bar, footer lock button, flat buttons). Every ForeverTank window uses it so they match. |
| `Core/Media.lua` | `FT.Media`: built-in textures and fonts plus optional LibSharedMedia |
| `Core/Launcher.lua` | addon compartment entry (globals named in the .toc) and minimap button via LibDataBroker + LibDBIcon when another addon has loaded them (not embedded: the official LibDBIcon is svn-only) |
| `Modules/Threat/Engine.lua` | threat data engine (module `Threat`) |
| `Modules/Threat/Bars.lua` | threat bars UI (child module `Threat.Bars`) |
| `Modules/Threat/Table.lua` | threat table window for the target (child module `Threat.Table`) |
| `Modules/PullTimer/PullTimer.lua` | pull panel, `/ft pull`, permission checks |
| `Modules/AutoMark/AutoMark.lua` | auto-marker |
| `Modules/Plan/Plan.lua` | raid plan data, permissions, AceComm sync, send queue, post to chat (module `Plan`) |
| `Modules/Plan/PlanUI.lua` | raid plan viewer window |
| `Modules/Ready/Ready.lua` | tank checklist engine: check registry, aura cache, events (module `Ready`) |
| `Modules/Ready/Classes/*.lua` | checks per class (`Common`, `Warrior`, `Paladin`, `Druid`) |
| `Modules/Ready/Consumables.lua` | consumable slots, class defaults, bag counts, potion cooldown, weapon enchant |
| `Modules/Ready/Enchants.lua` | enchant icon in the consumables box |
| `Modules/Ready/ReadyUI.lua` | the icon boxes (checklist and consumables share it), right-click menus, alert glow and screen flash |
| `Bindings.xml` | key bindings for the checklist and consumable icons |
| `Config/Options.lua` | AceConfig settings (`FT:OpenConfig()`) and AceDBOptions profiles |
| `media/` | logo and banner sources (not packaged) and `icon64.tga` (addon list icon) |
| `scripts/fetch-libs.ps1`, `scripts/fetch-libs.sh` | dev-only git fetch of Ace3 into `Libs/Ace3` |
| `.github/workflows/release.yml` | version tag -> BigWigs packager -> GitHub Release zip |

- **Adding a feature:** a folder under `Modules/` with an AceAddon module, a `profile.<section>` in `FT.defaults`, an entry in `FT.features`, a tab in `Config/Options.lua`, its files in the .toc, and the README and this file updated.
- **Adding a class check:** a setup function in `Modules/Ready/Classes/<Class>.lua` calling `Ready:AddCheck` (fields are documented at the top of `Ready.lua`).
- Each module implements `ApplySettings()`; the settings panel calls `FT:ApplySettings()` after every change.
- **Threat engine API:** `Threat:GetMobs()` returns the sorted mob list; the AceEvent message `Threat.MESSAGE` fires `(msg, mobs, listChanged)` on every change. Mob fields are documented at the top of `Engine.lua`. `/ft threat [watch]` prints them in game.
- **Threat bar clicks:** secure buttons can't be re-pointed in combat, so bar slots are bound out of combat to nearby hostile nameplates and re-bound at the pull with engaged mobs first. A non-secure display bar on top swallows the click whenever its mob isn't the unit the secure button would target, and shows a grey "x". Mobs that join mid-fight without a bound nameplate are display-only until combat ends, except on Forever when a slot's `/targetexact` macro already names that mob.

## Dev loop
1. Clone, then fetch libraries: `pwsh -File scripts/fetch-libs.ps1` (Windows) or `sh scripts/fetch-libs.sh` (Mac/Linux). `Libs/` is git-ignored.
2. Link the repo into `World of Warcraft/_forever_/Interface/AddOns/ForeverTank` (junction on Windows, symlink on Mac). Edits are live after `/reload`.
3. Adding or removing files in the .toc needs a full game restart.
4. There is no automated test harness. Verify in game: `/ft`, `/reload`, and BugSack/BugGrabber for Lua errors. Tell the maintainer exactly what to test.

## Releases and versioning
- SemVer tags: `vMAJOR.MINOR.PATCH`, with `-alpha.N` / `-beta.N` for test builds. Stay on `0.0.x` / `0.x` until the maintainer declares a public release (`v1.0.0`).
- Pushing a tag runs `.github/workflows/release.yml`: the BigWigs packager fetches the `.pkgmeta` externals, replaces `@project-version@` in the .toc, and publishes `ForeverTank-<tag>-forever.zip` on GitHub Releases.
- Players install from CurseForge (project 1840189, uploaded by the same workflow) or by unzipping the GitHub release into their AddOns folder (see README). No custom installers.
- In a dev checkout `FT.version` is `dev`, and tooltips and the settings title show just "ForeverTank" (`FT.title`).
