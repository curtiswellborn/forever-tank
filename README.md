<p align="center"><img src="media/banner.png" alt="ForeverTank: The Tank's Toolkit" width="800"></p>

# ForeverTank

A tank toolkit for **World of Warcraft: Forever**.

## Features

- **Threat bars** (the Mob threat window): one bar per mob you're fighting, in dungeons, raids and the open world. Green while you hold it, yellow when someone is close, red when a DPS or healer has it (with their name, so you know whom to rescue), and blue when another tank has it. Click a bar to target that mob (on Forever this targets by name, so in a pack of mobs with the same name the game picks which one). Where the game hides exact numbers in combat, the bars show who has aggro instead. A bar turns grey ("out of view") while no nameplate or target shows its mob, for example when it chases your healer out of nameplate range, so an old colour never fools you.
- **Threat table** (the Target threat window, `/ft table`): a small window with your target's threat: you, the other tanks, and anyone above the tank's threat, in red. The rest of the group stays out of it, so it fits a 40-player raid (non-tank rows are capped at 5 by default). In combat the game hides exact numbers, so it lists only players already above the tank; out of combat it ranks the top few. The window grows down or up as rows are added.
- **Pull timer**: one-click 5s, 10s, 15s and 20s countdowns, a custom time you set yourself, and a cancel button. Also works as `/ft pull 10` in macros.
- **Raid plan**: the group leader or an assist sets tank assignments (Skull: Tank A, Boss: Tank B, ...) and a note, and sends them to the group. Everyone with ForeverTank sees them with `/ft plan`, in a window that can stay open during the fight. Post to chat covers players without the addon.
- **Tank checklist**: a row of icons that adapts to your class and bounces when something needs doing. Click an icon (or bind it to a key) to fix it, in or out of combat. Paladins can right-click the aura, blessing or a seal to pick another one (out of combat), or swap their two seals. Hover the aura or blessing icon to see which ones are on you and who cast them. Right-click Righteous Fury to remove it.
  - Paladin: Righteous Fury, your aura (if another paladin already runs your first choice, it asks for your next one), your seal in combat (any seal you know, including Seal of Fury, plus an optional second seal to swap to), Holy Shield in combat (if you have the talent), and a blessing on you.
  - Warrior: Defensive Stance, Battle Shout, and a shield equipped.
  - Druid: Bear Form, Mark of the Wild and Thorns.
  - Every tank: a warning with one-click removal when Blessing of Salvation (which lowers your threat) is on you.
  - Timers show how long your buffs last. A buff from another player counts and shows in blue; when it runs low, the icon asks for yours.
  - Dual spec: the checklist shows only while you're in a tank spec. In your other spec it hides and the consumables switch to your off-spec items (see below). You can also set each talent set (primary, secondary) to tank spec, off-spec or hidden by hand; druids pick Off-spec for a cat set, since Feral counts as a tank spec.
- **Alerts**: choose how loudly the checklist and consumables ask for things. Off (colour only), Subtle (bounce, the default), Noisy (adds a sound and a glow when something drops off in combat) or Extreme (adds a big icon in the middle of the screen that fades out, and that you can drag into place).
- **Consumables**: a second box (`/ft cons`) with your food, flask, three elixirs, potion and weapon oil or stone. Each icon shows how long the buff lasts and how many you carry; click it to eat, drink or apply. The potion shows its cooldown. By default a missing one turns red only in raids (you can change that). Each slot starts with a good pick for your class (for a paladin: Lobster Stew, Flask of the Titans, Elixir of the Phalanx, Greater Arcane Elixir, Elixir of Holy Power, Greater Stoneshield Potion, Frost Oil; for a warrior: Clam Linguine, Flask of the Titans, Elixir of the Phalanx, Elixir of the Mongoose, Juju Power, Greater Stoneshield Potion, Elemental Sharpening Stone; for a druid: Clam Linguine, Flask of the Titans, Elixir of the Phalanx, Elixir of the Mongoose, Juju Power, Greater Stoneshield Potion, Dense Weightstone); right-click an icon to pick another item from your bags, or choose any item in the settings, and Reset to defaults brings the picks back. If you only have a weaker version (say Elixir of Defense instead of Elixir of Greater Defense), the icon uses it and gets an orange mark. The same mark shows when a different flask than yours is on you (say Supreme Power instead of Titans); clicking drinks yours, which replaces it.
  - Off-spec: the box keeps a second set of items for your other talent set, with its own picks (Ret paladin: Lobster Stew, Flask of Supreme Power, Elixir of the Mongoose, Greater Arcane Elixir, Elixir of Holy Power, Major Spellblasting Potion, Shadow Oil; Fury or Arms warrior: Smoked Desert Dumplings, Flask of Natural Aggression, Elixir of the Mongoose, Juju Power, Juju Might, Mighty Rage Potion, Elemental Sharpening Stone; cat druid: Swiftstrike Steak, Flask of Natural Aggression, Elixir of the Mongoose, Juju Power, Juju Might, Mighty Rage Potion, Dense Weightstone). It switches when you swap talents, and the settings edit each set on its own. You can also turn the box off in your off-spec.
  - Enchants: the last icon in the box turns red when something you wear has no enchant, and its tooltip names the slots with a recommended enchant for each. The tooltip of gear you wear shows the recommendation and the guides' other good picks (you can turn that off). Recommendations follow your talents, and tanks choose between defensive and offensive picks. They're advice only: any enchant counts. You choose which slots to check in the settings.
- **Auto-marker**: puts a skull (or any marker you choose) on your target while in combat. WoW Forever doesn't let addons place markers, so it does nothing there.

Other tanks are recognised by the Tank role or the raid's Main Tank assignment.

Type `/ft` in game for commands, or `/ft config` for settings.

## Install

**Easiest:** install ForeverTank from [CurseForge](https://www.curseforge.com/projects/1840189) with the CurseForge app, which also keeps it up to date. Other addon managers such as [WowUp](https://wowup.io) can install it from CurseForge or from this GitHub page.

**By hand** (the same download works on Windows and Mac):

1. Download the latest `ForeverTank-vX.Y.Z.zip` from [Releases](https://github.com/curtiswellborn/forever-tank/releases/latest) or CurseForge.
2. Close the game.
3. Unzip it into your AddOns folder, so you end up with an `AddOns/ForeverTank` folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns`
4. Start the game and check that **ForeverTank** is ticked in the AddOns list on the character screen.

To update by hand, repeat the steps with the newer zip (replace the old folder).

## Development

You don't need this to play.

```sh
git clone https://github.com/curtiswellborn/forever-tank.git ForeverTank
cd ForeverTank
pwsh -File scripts/fetch-libs.ps1   # Windows
sh scripts/fetch-libs.sh            # Mac / Linux
```

Then link the folder into `_forever_/Interface/AddOns` (a junction on Windows, a symlink on Mac) so edits show up after `/reload`.

### Releases

Releases are built automatically: pushing a version tag (`v0.2.0`, or `v0.3.0-beta.1` for a test build) runs GitHub Actions, which packages the addon with its libraries and publishes the zip on the Releases page.

## License

[GPL-3.0](LICENSE)
