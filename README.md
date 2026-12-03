# XLoot

[![Version](https://img.shields.io/github/v/release/Xuerian/XLoot?color=FF2222&label=Version)](https://github.com/Xuerian/XLoot/releases) [![Downloads](https://img.shields.io/curseforge/dt/14906?color=F16436&label=Downloads&style=flat-square)](https://www.curseforge.com/wow/addons/xloot) [![Discord](https://img.shields.io/badge/Discord-Join-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/vm8K2WfQUE) ![WoW Midnight](https://img.shields.io/badge/WoW-Midnight_12.1.5-8B0000?style=flat-square) ![WoW BCC](https://img.shields.io/badge/WoW-BCC_2.5.6-8B0000?style=flat-square) ![WoW MoP Classic](https://img.shields.io/badge/WoW-MoP_Classic_5.5.4-8B0000?style=flat-square) ![WoW Classic Era](https://img.shields.io/badge/WoW-Classic_Era_1.15.9-8B0000?style=flat-square) ![WoW Forever](https://img.shields.io/badge/WoW-Forever_1.60.1-8B0000?style=flat-square) [![License](https://img.shields.io/badge/License-All_Rights_Reserved-333333?style=flat-square)](LICENSE.txt)

XLoot improves looting in World of Warcraft by replacing the default loot frames with cleaner, more
informative, and highly configurable ones. It is supported on retail **Midnight (12.1.5)**, every
current Classic flavor, and **WoW Forever (1.60.1)**. Every module is optional and can be toggled like any
other addon.

> _Tested and in active use on Midnight (12.1.5), all current Classic flavors, and WoW Forever._

## Modules

- **XLoot Frame.** Replaces the loot window. Quality borders, item level, an optional per-item vendor
  sell price (as text or gold/silver/copper coin icons, and in item tooltips on the Classic flavors),
  **(new look)** and **(upgrade)** tags flagging uncollected appearances and item-level upgrades,
  one-click "link all" to chat (or automatic announce when the window opens), extensive appearance/skin
  options, and rule-based auto-looting: filter by category (currency, quest items, trade goods), by
  rarity (everything at or above a quality you choose), by gear (minimum quality and item level), by
  total vendor value, by a custom item list, or just grab everything, each rule applying solo, in
  groups, always, or never. **Speedy auto-loot** can instead vacuum a corpse instantly with no loot
  window (paced to avoid the fast-loot disconnect on big pulls), optionally limited to only your
  filtered items. Quest items can also take **a color of their own** on the name and row border, either a
  color you pick or your class color, covering both quest-type items and the ordinary drops your quest log
  asks you to collect.
- **XLoot Monitor.** A "toaster" loot feed for items you and others loot, so you can watch drops at a
  glance or move loot spam out of your chat box entirely. Shows item level, stack counts, quality
  coloring, and how many of an item you already own. It can surface gold the game only reports as a
  system message (world-quest rewards, gold purses), match your class colors, hide Blizzard's own loot
  pop-ups so they don't pile up, and let you right-click a row to dismiss it, with adjustable fade times.
  Quest items can take **a color of their own** here too, and are shown even when they fall below your
  quality thresholds.
- **XLoot Toast.** A Blizzard-style pop-up toast for notable loot as you receive it: item icon,
  quality-colored name, and a counting-up quantity, with same-item pickups coalescing onto one "+N"
  toast. Configurable quality threshold, item level, max on screen, fade time, spawn animation, sound,
  coloring, font, a movable anchor, and how toasts respond to the mouse (fully clickable, click-through,
  or click-through until Shift is held). When enabled it also hides Blizzard's own duplicate loot toast
  so you see only one. Off by default. **/xltd** previews it. Uses the Monitor's loot detection, so keep
  Monitor enabled for toasts.
- **XLoot Group.** Need / Greed / Transmog / Pass roll frames with a timer. On retail and WoW Forever the
  window **shows who rolled and who won**: roll counts build on the buttons, then it names the winner in
  their class color (or "Pass: All"), waiting for the result rather than vanishing the moment you choose.
  On by default. Turn it off under **/xloot → Group Loot → What rolls to show → Show roll results**. The
  Classic flavors always show the counts, with no setting. Optional roll-frame **highlight** (green upgrade, blue
  uncollected appearance), **per-item auto-roll** rules set by Shift-clicking a roll button, and an
  **urgent timer** that reddens as the roll runs out.
- **XLoot Master.** A configurable master-looter interface: assign loot from a right-click menu, with
  class submenus, special recipients (banker, disenchanter, self), raid rolls, and award announcements.
  Fully supported on the **Classic flavors**, where master loot has always existed. Blizzard brought
  master loot back to **retail in 12.0.5, but only on Chinese (CN) realms**, so XLoot now includes a
  retail path too. ⚠️ **The retail path is experimental and unverified.** None of us can log into a CN
  realm to test the live loot-assignment flow, so on retail it is unconfirmed. CN-realm feedback (works
  or doesn't) is very welcome. Open its options with **/xlml**.

## Using XLoot

- **/xloot** opens the options (also under Game Menu → Options → AddOns → XLoot).
- **/xlm** toggles the Monitor anchor to drag the loot feed where you want it.
- **/xlg** toggles the Group anchor to position the roll frames.
- **/xltd** previews a few toasts to position the Toast anchor and try the settings.
- **/xlgd** previews sample roll frames, including the roll-results display.
- **/xlml** opens the Master Loot options (Classic flavors, experimental on retail CN).

An optional **minimap icon** puts a coin button on your minimap: left-click opens the options,
right-click shows the What's New summary, and you can drag it anywhere around the minimap edge. Turn it
on under **/xloot → Minimap icon**. Off by default. XLoot is also offered to **broker displays** such as
Titan Panel, ChocolateBar, and ElvUI's datatexts, so you can put it on a bar instead, whether or not the
minimap button itself is shown.

Every option has a mouseover tooltip explaining what it does. Don't want a module?
Disable XLoot Frame / Monitor / Toast / Group / Master individually in the AddOns list.

After an update, XLoot can show a short **What's New** summary, as a popup, a quiet clickable chat link,
or nothing at all (your choice under **/xloot → After an update**). New features ship **off by default**,
so an update rarely changes how your looting behaves until you turn something on. When an update does turn something
on by default, its What's New entry says so.

## Installing

XLoot lives on [CurseForge](https://www.curseforge.com/wow/addons/xloot). To run it from source instead
(for testing or contributing), all required libraries are bundled, so the repo loads with no extra
downloads. Either copy this folder into `World of Warcraft/_retail_/Interface/AddOns/` named `XLoot`, or
point a directory junction there (no admin needed):

```cmd
mklink /J "C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\XLoot" "<path to this repo>"
```

## Reporting issues

Please check the [issue tracker](https://github.com/Xuerian/XLoot/issues) and open a new issue if your
problem isn't already reported. You can also join the [community Discord](https://discord.gg/vm8K2WfQUE)
for help, feedback, and updates.

## Credit & license

XLoot was created and maintained for years by **Xuerian**, and all credit for the original work is his.
It is now maintained by [wheelbarrel00](https://github.com/wheelbarrel00) **with his blessing**. See
[LICENSE.txt](LICENSE.txt).

If you'd like to support the project, there's a
[Donate button on the WoWAce page](https://www.wowace.com/projects/xloot).
