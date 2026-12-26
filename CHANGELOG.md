# Changelog

All notable changes to cortex-daily are listed here. Versions follow semantic versioning.

## 1.3.0 (2026-12-26)

### Fixed
- The daily reward prompt now waits until you finish character selection, spawn, and control your player. Leaving a character clears their pending prompt.

## 1.2.0 (2026-12-24)

### Changed
- Added a connecting path across each week row in `/daily` that fills up to the current day, with larger coins for milestones and the largest size reserved for a final-day milestone.
- Claimed days in `/daily` now keep their reward image underneath a corner check badge instead of replacing the art with a bare check mark.
- The side readout in `/daily` now displays the next upcoming milestone and how many days away it is.
- Cash and bank rewards automatically pull the inventory's `money` item image; set `image = false` on a reward entry to use the money icon instead.
- Coins now render with a solid bottom rim, `/daily` staggers its cells across the grid on open, and claiming animates the check badge stamping onto the coin.
- Connected the coins in the bottom claim strip with a progress line and aligned all day numbers on a single horizontal baseline.
- Added a dark outline around text in the claim strip so labels, prompts, and day numbers stay legible over bright surfaces.

### Fixed
- Refused claims while `/daily` is open (such as a full inventory) now display the reason inside the calendar's side panel instead of behind it as a notification.
- Claiming a reward inside `/daily` no longer draws the reward notification over the calendar's side panel; the notification now appears when the calendar closes.

## 1.1.0 (2026-12-10)

Drop-in update. Replace the folder; your config carries over.

### Changed
- Lighter while the calendar is open: it checks for a progress bar twice a second instead of every frame, and keeps its Cortex Library handle instead of looking it up on every call.

## 1.0.0

First release.

### Added
- **Playtime-earned daily rewards**: server-authoritative minute tracking with AFK movement and turn filtering (`Config.Playtime.afkAfterMinutes`, passenger filtering, or `minutesToUnlock = 0` for instant join unlock).
- **Calm-moment floating coin reveal**: when today's reward unlocks, Daily waits until the player is not in combat, aiming, dead, in a cutscene, in a menu, driving fast, answering another prompt or watching a progress bar, then raises today's run of coins at the bottom of the screen.
- **One-key claim with coin flip and confetti**: integrates with `cortex-lib` 4.1.0+ (`keys.ask` / `keys.askActive`) to place the claim key directly under the coin (gracefully falling back to the bottom-right prompt list on 4.0.0), flips the coin on claim with accent-coloured confetti and milestone bursts, supports reduced-motion mode, and honours per-player Cortex settings for reveal and reminder timing.
- **`/daily` month view**: full cycle grid (seven coins per row) with keyboard and d-pad navigation, large right-hand detail readout, screen blur, movement hold and configurable default keybind.
- **Automatic item photos**: reads item and weapon art directly from `ox_inventory`, `qb-inventory`, `ps-inventory`, `lj-inventory`, `qs-inventory`, `codem-inventory`, `origen_inventory`, `tgiann-inventory`, `esx_inventoryhud` or a custom `Display.imagePath`, with automatic edge contrast adjustment and icon fallback.
- **Multi-framework auto-detection**: Qbox (`qbx_core`) + `ox_inventory` and Standalone tested in game; `qb-core` + `qb-inventory`, `es_extended` (ESX) and `ox_core` bridges included and kept editable under `server/bridge/`.
- **Automatic storage**: `oxmysql` self-creating and self-migrating tables (schema 2) with server KVP fallback when no database is present.
- **Transactional payout ledger**: single-flight server claim lock, inventory room check before spending a day, idempotent operation IDs, automatic retry of owed lines up to 5 attempts, and automatic payout of earned-but-unclaimed days so nothing earned is lost.
- **Bonus tracks & codes**: stack extra daily and milestone rewards via ACE permissions, job/gang groups, custom `check` functions, `/dailyadmin grant`, server exports or `/dailycode` redemptions, with optional mid-cycle backfill (`Config.BonusBackfill`).
- **Winter Run seasonal mode (`winter-2026`)**: ready-to-enable dated season calendar (`2026-12-14` through `2027-01-06`) with a curated 21-day reward schedule (`Rewards.SeasonDays['winter-2026']`) and 3 built-in catch-up days (`ends` support on seasons, plus `Streak.onMiss = 'hold'` and `BonusBackfill = true`). Flip `Config.Cycle.mode = 'season'` in `config/server.lua` to activate.
- **Optional store-sale layer (off by default)**: Tebex `dailygrant` / `dailyremove` integration, Creator PLA reward validation, trials, catch-up days and `/dailyadmin store` stats — shipped disabled by default (`Config.Store.showLocked = false`, `Config.Store.nudge = false`, `sell = false`) for servers that choose to opt in.
- **Staff tooling & developer API**: `/dailyadmin` commands (`info`, `minutes`, `ready`, `day`, `reset`, `grant`, `revoke`, `code`, `store`, `order`), optional Discord webhook audit log, server exports (`getState`, `isReady`, `hasTrack`, `grantTrack`, `revokeTrack`, `grantAccount`, `removeOrder`, `addMinutes`, `registerReward`) and local claim/ready events.
