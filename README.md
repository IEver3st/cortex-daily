# Cortex Daily

Players earn today's reward by playing. When it is ready, a short run of coins rises at the bottom of the screen at a calm moment, one key claims it, the coin flips, a notice says what landed, and the run leaves. `/daily` opens the whole month.

Free. Needs [cortex-lib](../cortex-lib) 4.1.0+ (puts the claim key directly under the coin; on 4.0.0 it shows in the prompt list at the bottom right instead). Works with Qbox, QBCore, ESX, ox_core or no framework at all.

## How it plays

- **Earned by playing.** Minutes count on the server once a minute. Standing still for `afkAfterMinutes` throws those minutes away; passengers count as still. Set `minutesToUnlock = 0` to make the reward ready on join.
- **It finds you.** When the day unlocks, Daily waits until you are not fighting, aiming, dead, in a menu, in a cutscene, driving fast, answering another prompt or watching a progress bar. Then the run rises with today's coin large in the middle and `Y Claim` under it. Claiming flips the coin and throws confetti in the player's accent colour; milestones get a bigger burst. Reduced motion swaps the coin with no animation. It leaves after `announceSeconds` and comes back after the player's reminder time if still unclaimed.
- **`/daily`** opens the month: every day of the cycle as a coin with its reward named under it, seven to a row, joined by a path that fills in the player's accent up to today. Claimed days keep their picture and gain a check. The arrow keys or d-pad move across it, and the day under the cursor reads large on the right with what each bonus track adds and how far off the next milestone is. The game is dimmed and blurred behind it and movement is held while it is open. `/daily` again, Cancel (X), Esc or Backspace closes it. It will not open while driving faster than `Display.calmDriverSpeed`. Players can bind a key to it in FiveM's key bindings; `Config.Key` sets a default for new players.
- **Nothing else brings it up.** The run shows when a reward is ready, on the reminder, and on `/daily`. cortex-lib's Look key does not show it. `Y Claim` and `Y Unlock` only exist while the run or the month is on screen.
- **One day at a time.** If a player earns a day and never claims it, it is paid automatically the next time they earn a day, so nothing earned is lost.
- **Item photos.** Item and weapon rewards show your inventory's own picture of the item on the coin, with nothing to set up. See [Item photos](#item-photos).
- **Bonus tracks** pay in the same claim. Their coin rides on the corner of the day coin in the track colour.
- **A track you sell** shows on the run as locked coins and one track coin with `Y Unlock`, which opens your store. See [Selling a track](#selling-a-track).

Players can turn off the automatic reveal and pick the reminder time in Cortex settings, Daily tab.

## Install

1. Drop `cortex-daily` into your resources folder.
2. `ensure cortex-daily` after `cortex-lib`, your framework, your inventory and `oxmysql`.
3. Start the server and read the line it prints:

```
[cortex-daily] ready: framework qbox, inventory ox_inventory, storage oxmysql schema 2, 30-day loop, 2 bonus track(s), 15 min to unlock, reset 06:00 UTC+0, config clean
```

That line names what was picked. Config mistakes are listed above it with the file, the key and what was used instead. Reward items your inventory does not know are listed by name.

Tables create and migrate themselves. Without oxmysql, Daily stores everything in server KVP.

## Frameworks

| Framework | Status | Identity | Money |
| --- | --- | --- | --- |
| Qbox + ox_inventory | Tested in game | citizenid | `AddMoney` with an operation id per reward line |
| QBCore + qb-inventory | Included, untested | citizenid | `Player.Functions.AddMoney` |
| ESX | Included, untested | identifier | `addAccountMoney` (`cash` maps to `money`) |
| ox_core | Included, untested | charId | `addBalance`; cash is the ox_inventory `money` item |
| Standalone | Tested in game | licence | `Config.Standalone.money` (see below) |

Detection order is qbx_core, qb-core, es_extended, ox_core, then standalone. Force one with `set cortex_daily_framework qbox|qbcore|esx|ox|standalone`. Inventory detection is ox_inventory, qb-inventory, then ESX's own; force with `set cortex_daily_inventory ox_inventory|qb-inventory|esx|none`. Storage: `set cortex_daily_storage auto|oxmysql|kvp`.

The bridges live in `server/bridge/` and stay readable in the release, so you can adapt one to a fork.

## Configuration

Config files carry no comments; everything is explained here.

### config/shared.lua

| Key | Default | Meaning |
| --- | --- | --- |
| `Config.Locale` | `'en'` | File in `locales/`. Missing keys fall back to English |
| `Display.announceSeconds` | `15` | How long the run stays up on its own (5 to 120) |
| `Display.remindMinutes` | `30` | Default reminder for players: 0, 15, 30 or 60 |
| `Display.senderColor` / `senderIcon` | `#e6c07e` / `star` | How the Daily sender looks in notices |
| `Display.calmDriverSpeed` | `8.0` | Above this speed (m/s) a driver is too busy for the reveal |
| `Display.claimSound` | `true` | A claim plays a cash sound and a milestone a rank-up sound, through the player's notification sound setting. `false` uses their usual notice sound |
| `Display.photos` | `true` | Item and weapon coins show the inventory image. `false` puts icons on every coin |
| `Display.imagePath` | `''` | Where item images live, when Daily cannot find them itself. A folder (`'nui://my-inventory/web/images'`) or a link with `{name}` in it (`'https://cdn.example.com/items/{name}.png'`). Empty reads them from the inventory |
| `Config.Command` | `'daily'` | Opens the month, and closes it |
| `Config.Key` | `''` | Default key for that command. Empty leaves it unbound; players bind it under FiveM's key bindings |
| `Config.CodeCommand` | `'dailycode'` | Redeems a code |

### config/server.lua

| Key | Default | Meaning |
| --- | --- | --- |
| `Identity` | `'character'` | `character` tracks each character; `license` shares one run across a player's characters. Standalone always uses the licence |
| `Playtime.minutesToUnlock` | `15` | Minutes of play before today is ready. 0 makes it ready on join |
| `Playtime.afkAfterMinutes` | `10` | Still this long and those minutes do not count. 0 turns AFK detection off |
| `Playtime.afkMoveMetres` / `afkTurnDegrees` | `1.0` / `15` | Moving or turning this much counts as active |
| `Day.resetHour` | `6` | Hour the day rolls over |
| `Day.utcOffsetHours` | `0` | Your timezone against UTC, so `resetHour` is your local hour. The server's own clock zone does not matter |
| `Streak.graceDays` | `1` | Days a player can miss without breaking the streak |
| `Streak.onMiss` | `'hold'` | Past grace: `hold` keeps their place in the cycle, `back` moves them back one day per extra missed day, `reset` starts the cycle over. The streak count resets in every case |
| `Cycle.mode` | `'loop'` | `loop` repeats the cycle forever. `season` runs dated seasons (below) |
| `BonusBackfill` | `true` | When a player gains a track mid-cycle, their next claim also pays that track's bonuses for the days they already claimed this cycle. A track can override it with `backfill = false` |
| `Codes.attemptsPerWindow` / `windowSeconds` | `5` / `300` | Code tries per player before they are told to wait |
| `AdminAce` / `AdminCommand` | `cortexdaily.admin` / `dailyadmin` | Staff command and the ACE that opens it |
| `Webhook` | convar `cortex_daily_webhook` | Discord webhook for staff actions, codes and payout problems |
| `WebhookClaims` | `false` | Also send every claim to the webhook |
| `Standalone.money` | `nil` | Standalone only: `function(source, account, amount, info) return true end`. `info` has `reason` and `operationId`. Return `true` when paid, `false` to keep it owed; anything else marks it uncertain. Without it, money lines are skipped and logged |

### Seasons

The default `loop` runs all year: day 30 pays, and the next claim is day 1 again. Leave it there unless you want an event with dates on it.

`season` swaps the loop for dated runs. List as many as you like, a year ahead if you want:

```lua
Config.Cycle = {
    mode = 'season',
    seasons = {
        { id = 'spring-2027', name = 'Spring Run', starts = '2027-03-20', ends = '2027-04-18' },
        { id = 'summer-2027', name = 'Summer Run', starts = '2027-06-21', ends = '2027-07-20' },
    },
}
```

- **Rewards.** Give a season its own list with `Rewards.SeasonDays['<id>'] = { ... }` in `config/rewards.lua`; otherwise it uses `Rewards.Days`.
- **Length and catch-up.** A season runs from `starts` through `ends` (inclusive), or for as many days as its reward list when `ends` is left out. Make the window longer than the list and players get that many days to spare. With `Config.Streak.onMiss = 'hold'` (default) they keep their place when they miss a day.
- **On screen.** The run shows the season's name (`"Spring Run, day 12"`).
- **Between seasons nothing is earned.** Switch back to `loop` when a season ends if the next one is not close. An earned day that was never claimed is paid when the next season starts. A player who finishes early is done until the next season.

**Winter Run** (`winter-2026`, December 14, 2026 to January 6, 2027) ships as a finished example: 21 rewards across 24 days. Copy its list in `Rewards.SeasonDays` as a starting point for your own.

### config/rewards.lua

`Rewards.Days` is the cycle, 7 to 31 entries. Each entry is `{ reward = ..., milestone = true }` or `{ rewards = { ..., ... } }` for several things on one day. `label` and `icon` on an entry override what the coin shows. Milestones draw a larger coin.

| Helper | Example |
| --- | --- |
| Money | `Money(5000, 'bank')`. Accounts are your framework's (`cash`, `bank`, ...) |
| Item | `Item('repairkit', 2, { label = 'Repair kit', icon = 'wrench', metadata = { ... } })` |
| Weapon | `Weapon('WEAPON_PISTOL', 24)`. Without an inventory, the weapon is given to the ped and is not saved |
| Mystery | `Mystery('Mystery crate', { { weight = 50, reward = Money(2500) }, { weight = 5, reward = Item('ifaks', 2) } })`. Rolled on the server once per day; refusing for lack of room does not reroll |
| Custom | see below |

Icons: `money`, `bank`, `box`, `shield`, `heart`, `plus`, `key`, `car`, `star`, `bolt`, `wrench`, `phone`, `fuel`, `gun`, `ammo`, `gift`, `food`, `clock`, `house`, or one or two letters. Items get a guess from their name when you leave it out.

#### Item photos

An `Item` or `Weapon` reward shows the image your inventory already has for it. Daily asks the inventory on the player's client, so there is nothing to copy and nothing to configure. When there is no image, or it fails to load, the coin shows its icon; a failed image is tried again the next time the run updates, two minutes later at the earliest.

| Coin | Shows |
| --- | --- |
| Today's coin, milestone coins, the coins around today while it announces | The photo |
| Every day in `/daily` | A coin with the photo, the reward's name and the day under it. Milestone days are larger |
| A cycle with more than five milestones | Milestone coins shrink to 36 px at 1080p and show the icon; the ones that do not fit become tall ticks, nearest upcoming first |
| Claimed days | The photo on the player's accent with a check badge. Small coins show only the check |
| Money days | Your inventory's `money` picture, or the money icon when it has none |
| Mystery days | `?` until the claim; the flip shows the photo of what was won |
| Bonus track riders and the track coin | Their icon, in the track colour. In `/daily` a day with two tracks carries both, one on each side |

Inventory art is drawn for a dark panel and varies a lot. Daily measures each image once: a mostly dark item gets a thin light edge on the dark coins, a mostly pale one a thin dark edge on today's light coin, and everything else is left alone.

Any reward and any day entry takes an `image`:

```lua
Item('lockpick', 2, { image = false })
Money(5000, 'bank', { image = 'nui://my-resource/images/cash-stack.png' })
Custom({ label = 'Garage slot', icon = 'house', event = 'my-garages:slot', image = 'https://cdn.example.com/garage.png' })
{ reward = Item('armour', 1), image = 'nui://my-resource/images/vest.png' }
```

`false` keeps the icon. A link starts with `nui://` or `https://` and is 200 characters at most. Money uses the picture of the inventory's `money` item; `image = false` puts its icon back. Custom rewards show their icon unless you give them an image. A mystery day keeps its `?` until it is claimed, then shows what was won. Transparent square PNGs look best.

| Inventory | Status | Image read from |
| --- | --- | --- |
| ox_inventory | Tested in game | `Items(name).client.image`, else the `inventory:imagepath` convar and `<name>.png` |
| qb-inventory, ps-inventory, lj-inventory, qs-inventory, origen_inventory | Included, untested | `html/images/`, file name from `QBCore.Shared.Items[name].image` |
| codem-inventory | Included, untested | `html/itemimages/` |
| tgiann-inventory | Included, untested | `nui://inventory_images/images/` |
| esx_inventoryhud | Included, untested | `html/img/items/<name>.png` |
| Anything else | | Set `Display.imagePath` |

If your inventory keeps its images somewhere else, `Display.imagePath` wins over all of the above.

#### Bonus tracks

```lua
Rewards.Tracks.supporter = {
    label = 'Supporter',
    color = '#ab9cf2',
    icon = 'money',
    unlock = { ace = 'cortexdaily.track.supporter', groups = { police = 0 }, codes = true, check = function(source, identity) return false end },
    every = Money(250),
    days = { [7] = Money(2500), [30] = Money(10000, 'bank') },
    backfill = true,
}
```

The track's key (`supporter` here) is its id: 24 letters, digits, `-` or `_` at most, and not `refund`, `refunded`, `chargeback`, `expired`, `expiry` or `removed`. A track is on for a player when any unlock matches: the ACE, a job or gang at the minimum grade (on ESX also the admin group), a grant from a code, staff or export, or your `check` function. `every` pays on each day without its own entry in `days`.

#### Custom rewards

```lua
Custom({ label = 'Free car wash', icon = 'car', event = 'my-carwash:server:voucher' })
Custom({ label = 'Regular title', icon = 'star', run = function(source, context) return true end })
Custom({ label = 'Garage slot', icon = 'house', export = { 'my-garages', 'giveSlot' } })
Custom({ label = 'Crew points', icon = 'bolt', handler = 'crewPoints' })
```

`context` has `identity`, `day`, `step`, `track`, `operationId`, `label` and your `data` table. Return `true` when paid and `false` to keep it owed; an error marks the line uncertain for staff to check. Events cannot report back, so they count as paid. `handler` names a function registered with the `registerReward` export.

## Selling a track

> **Off by default (included, untested in live Tebex production).** Out of the box `Config.Store.showLocked = false`, `Config.Store.nudge = false`, and `Rewards.Tracks.supporter.sell = false`, so no store prompts, locked track coins, or paid order handlers are active until you opt in.

A bonus track can optionally be linked to your store: a supporter pass that adds its own reward to every daily claim. When enabled (`Config.Store.showLocked = true`, `Config.Store.nudge = true`, and a `sell` block on the track), Daily shows it on the run, sends the player to your Tebex page, takes the purchase from Tebex, and takes it back on a refund.

```lua
Rewards.Tracks.supporter = {
    label = 'Supporter',
    color = '#ab9cf2',
    icon = 'heart',
    unlock = { ace = 'cortexdaily.track.supporter', codes = true },
    sell = {
        url = 'https://yourserver.tebex.io/package/1234567',
        trialDays = 0,
        catchUpDays = 7,
    },
    every = Item('bandage', 1),
    days = { [7] = Item('repairkit', 2), [14] = Item('armour', 1), [30] = Item('ifaks', 5) },
}
```

| Key | Default | Meaning |
| --- | --- | --- |
| `sell.url` | none | Your package or category page, `https://` only. Without it the track still takes orders but shows no offer and starts no trials |
| `sell.trialDays` | `0` | Every player gets the track free for this many days, once, the first time they join after you turn it on (0 to 30). A trial never pays days from before it started |
| `sell.catchUpDays` | `7` | How many days of rewards a buyer's next claim pays, today's included (0 to 31; 0 and 1 both pay today only). A timed order never reaches back further than its own length. Orders belong to the account, so each of the buyer's characters gets the catch-up. Days a player already claimed during a free trial are not paid again |

### What the player sees

- On the run, the track's milestone days carry a hollow coin with a lock in the track colour. Reading one says what it would add: "Day 14, Supporter would add Armour vest". In `/daily` each track has its own line beside the day.
- In `/daily`, the track has its own coin under the day on the right, one step past the last day. Moving onto it reads "Unlock and your next claim adds 7 rewards", puts `Y Unlock` beside it and dims the days it does not pay on. Y opens your store page through FiveM's own link confirmation.
- On a milestone day the claim adds one notice naming what the track would have paid.
- When the purchase lands, the run rises with confetti in the track colour, the locks are gone, and the next claim pays the catch-up in one line.
- A timed pass shows its days left on the track coin. In its last `remindDays` it offers `Y Renew` and reminds the player when they join.
- A player who buys during a free trial stops seeing the trial and the offer straight away.

`Config.Store.showLocked = false` hides the locked coins, the track coin and the milestone notice. `nudge = false` drops only the milestone notice.

### Tebex

Create a package for the track and give it game server commands. Leave "Require player to be online" off: Daily keeps the order and applies it the moment the player joins. Set the package's maximum quantity to 1.

One-time purchase (30 days, or `0` days for good):

| When | Command |
| --- | --- |
| Purchase | `dailygrant {id} supporter 30 {transaction}-{packageId}` |
| Refund | `dailyremove {transaction}-{packageId} refund` |
| Chargeback | `dailyremove {transaction}-{packageId} chargeback` |

Subscription (give a day more than the billing period so a late payment does not cut the player off):

| When | Command |
| --- | --- |
| Purchase and Renewal | `dailygrant {id} supporter 31` |
| Refund | `dailyremove {id} supporter refund` |
| Chargeback | `dailyremove {id} supporter chargeback` |
| Expiry | nothing; the days run out by themselves |

- `{id}` is the buyer's Cfx.re id. Daily also takes `fivem:`, `license:`, `license2:`, `discord:` or `steam:` followed by the id.
- The last argument is the order id. Tebex may send a command twice; a second grant with the same order id changes nothing. With no order id, the same grant arriving again within ten minutes is ignored.
- With an order id, days stack. A second 30 day order starts when the first one ends, and removing an order takes away exactly that order.
- Without an order id, a grant runs from the moment it arrives. That is what a renewal needs: the spare day covers a late payment and never piles up.
- `dailyremove {id} supporter refund` takes back only what was granted without an order id and is still running. One-time orders, staff orders, trials and months that already ran out stay as they are.
- An order id cannot start with `auto:` or `trial:`; Daily uses those itself.
- A refund by order id that arrives before its purchase is remembered, and the purchase is refused when it shows up.
- Both commands only run from the server console, which is where Tebex sends them. A command that arrives before Daily has started is held and applied at startup. One that fails (a typo in the track name, storage down) is kept; fix the cause and run `/dailyadmin order retry`.

Selling through your own script instead: `exports['cortex-daily']:grantAccount(account, track, days, order)` and `removeOrder(order, reason)` do the same from the server.

### Staying inside the rules

FiveM servers sell under Rockstar's Creator Platform License Agreement. Read the current text yourself. Daily enforces the parts that apply to a reward track, at startup, on any track with a `sell` block:

- **No money or anything that works as money.** `Money(...)` lines and the items in `Config.Store.currencyItems` are dropped from a sold track.
- **No chance.** `Mystery(...)` is dropped from a sold track. What a buyer gets on each day is fixed and shown before they pay.
- **No weapons** unless you set `Config.Store.allowWeapons = true` and have checked that yours are allowed. Ammo and attachments are ordinary items to Daily and are not checked; leave them off a sold track unless you have checked them too.
- **Custom rewards** are kept, with one warning in the console: only you know what they give.

Each dropped line is named in the startup log. `dailygrant` refuses a track with no `sell` block, so a paid order can never land on rewards that were not checked. If you sell a track through codes or an ACE role instead, give it a `sell` block as well: a track with no `sell` block that unlocks by ACE or code and pays money, a mystery pool or a weapon gets a warning at startup. `sell = false` says the track is never sold and hides that warning.

### Seeing what it earns

`/dailyadmin store` reads the newest 20,000 orders and prints, per sold track: players holding it now, how many end within 7 days, all orders with how many were refunded, charged back, expired (only when a `dailyremove` said so) or removed, how many times the store page was opened from the run, trials started and trials that turned into an order, and paid orders whose buyer has not joined yet.

| Command | Does |
| --- | --- |
| `store` | The numbers above, and any store command that never applied |
| `order grant <account> <track> <days> [order]` | Gives a track by hand, recorded as a staff order |
| `order remove <order>` | Takes one order back |
| `order move <order> <account>` | Moves an order to another account, for a buyer who paid on the wrong one |
| `order list <account>` | The newest 12 orders on an account |
| `order retry` / `order clear` | Runs the kept store commands again, or forgets them |

`<account>` also takes `sid:<server id>` for a player who is online.

Server event (local): `cortex-daily:trackUnlocked(source, track, kind)` fires when a store order, staff order or trial reaches an online player; `kind` is `store`, `staff` or `trial`. Use it for a thank-you message or a Discord role.

| Key | Default | Meaning |
| --- | --- | --- |
| `Store.showLocked` | `false` | Show locked coins and the track coin (opt-in store-sale layer) |
| `Store.nudge` | `false` | Add the "would have added" notice to milestone claims (opt-in store-sale layer) |
| `Store.remindDays` | `3` | A timed pass offers Renew and reminds on join in its last days (0 turns it off) |
| `Store.allowWeapons` | `false` | Allow `Weapon(...)` on a sold track |
| `Store.currencyItems` | `money`, `cash`, `black_money`, `dirty_money`, `markedbills` | Item names treated as money on a sold track |
| `Store.grantCommand` / `removeCommand` | `dailygrant` / `dailyremove` | Console command names |

## Payouts you can trust

- Claim is one server event with no arguments, rate limited, with one claim in flight per player.
- Before anything is paid, the claim row (unique per player and day) and the new progress are written in one transaction. A second claim for the same day is refused.
- Items are checked for room first; the player is asked to make room and nothing is spent.
- A line the framework or inventory rejects is kept as owed and retried when the player loads in and on their next claim, up to 5 tries. Money calls carry the operation id `cortex-daily:<identity>:<day>:<line>` so a framework that deduplicates can.
- A line that may or may not have landed (an error, or the server stopping mid-payout) is marked uncertain and logged, never paid twice by itself.

## Staff

`/dailyadmin` works in game for players with `cortexdaily.admin` or `command.dailyadmin`, and from the server console.

```
add_ace group.admin cortexdaily.admin allow
add_ace identifier.fivem:123 cortexdaily.track.supporter allow
```

| Command | Does |
| --- | --- |
| `info <id>` | Day, streak, minutes, pending day, owed lines, active tracks |
| `minutes <id> <n>` | Sets today's minutes |
| `ready <id>` | Makes today ready now |
| `day <id> <step>` | Moves a player to a day of the cycle |
| `reset <id>` | Starts the cycle over (today stays claimed if it was) |
| `grant <id> <track> [days]` | Grants a track, permanent without days. Days add to an existing grant |
| `revoke <id> <track>` | Removes a granted track. ACE and job unlocks still apply |
| `code create <track> [days] [uses] [validDays] [CODE]` | Creates a code. `uses` 0 is unlimited. Leave out CODE for a random one |
| `code list` / `code delete <CODE>` | |

Every staff action, code redemption and payout problem is printed to the console and sent to the webhook when one is set.

If a player's saved progress cannot be read, Daily leaves it untouched and that player gets no daily rewards until it is fixed; the console names them. Delete their row in `cortex_daily_players` (or the KVP key `cortex-daily:p:<id>`) to start them fresh.

Players redeem with `/dailycode CODE`. Each player can use a code once.

## For developers

Server exports:

| Export | Returns |
| --- | --- |
| `getState(source)` | `{ identity, step, streak, best, total, cycles, minutes, required, pending, status, owed, tracks }` or nil |
| `isReady(source)` | true when a day is waiting to be claimed |
| `hasTrack(source, track)` | |
| `grantTrack(source, track, days?)` / `revokeTrack(source, track)` | ok, expiry |
| `grantAccount(account, track, days, order?)` | ok, result. A store order for an account that may be offline |
| `removeOrder(order, reason?)` | ok, result. `reason` is `refund`, `chargeback` or `expired` |
| `addMinutes(source, minutes)` | Adds play time, for example from your own activity tracking |
| `registerReward(name, fn)` | Registers a `handler` for custom rewards |

Server events (local, `AddEventHandler`): `cortex-daily:claimed(source, payload)` after every claim and `cortex-daily:ready(source)` when a day unlocks. Client event: `cortex-daily:claimed(payload)`. The payload has `day`, `step`, `label`, `milestone`, `streak`, `status`, `auto` and `lines`.

## Performance

Measured on Qbox test server (`b3258`, 1 player, 500-frame native client profiler): **0.00 ms idle**, **0.04 ms with the `/daily` month grid open**. No client thread runs while the run is hidden. While it is up, a 250 ms check watches the pause menu and progress bar; the month holds controls and reads navigation keys every frame. The NUI is unmounted when hidden. The server ticks once a minute and only for players who can still earn today.

---

## More from Cortex

Cortex Daily is free and stays free.

> **More for your server:** Browse the full Cortex script catalog on [**gsdmods.com/scripts**](https://gsdmods.com/scripts?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=year-round-hook), or get every paid script in one membership with [**Cortex All-Access**](https://gsdmods.com/scripts/cortex-all-access?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=year-round-all-access).

### Standout Paid Scripts

| Script | What it adds |
| --- | --- |
| [**Cortex PolCam**](https://gsdmods.com/scripts/cortex-polcam?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=polcam) | Helicopter FLIR camera with vehicle/ped tracking, thermal/NVG & synced searchlight |
| [**Cortex MDT**](https://gsdmods.com/scripts/cortex-mdt?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=mdt) | Full police CAD/MDT with live PolCam/CCTV feeds (pairs natively with free `ALPR` & `Dispatch`) |
| [**Cortex Arges**](https://gsdmods.com/scripts/cortex-arges?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=arges) | Remote articulated patrol roof spotlights with look-to-aim, car tracking & QR remote |
| [**Cortex Caseboard**](https://gsdmods.com/scripts/cortex-caseboard?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=caseboard) & [**Whiteboard**](https://gsdmods.com/scripts/cortex-whiteboard?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=whiteboard) | Red-string detective corkboards & 28 live drawable boards everyone sees in real time |
| [**Cortex Computer**](https://gsdmods.com/scripts/cortex-computer?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=computer) | Playable in-world desktop computers & synced multi-monitor setups |
| [**New & Full Catalog →**](https://gsdmods.com/scripts?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=catalog) | Zoned Weather, Synced Fireworks, 3D Police Bumper Grappler, Banking, Vending, HUD & more |

### Save with Bundles (One-Time or All-Access)

- [**Cortex LEO Kit**](https://gsdmods.com/scripts/cortex-leo-kit?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=bundle-leo) — Complete unified police stack in one lifetime purchase.
- [**Cortex Complete**](https://gsdmods.com/scripts/cortex-complete?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=bundle-complete) — 21-script Season 1 lifetime collection, zero subscription.
- [**Cortex Interface Kit**](https://gsdmods.com/scripts/cortex-interface-kit?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=bundle-interface) — HUD, Chat, Spawn, Multicharacter & Loading Screen in one design.
- [**Cortex All-Access**](https://gsdmods.com/scripts/cortex-all-access?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=bundle-all-access) — Every current paid script + every new release on day one (monthly or annual).

### Support & Updates

- **Discord:** [discord.gg/gsdmods](https://discord.gg/gsdmods): setup help, config presets & release pings
- **Docs:** [gsdmods.com/docs](https://gsdmods.com/docs?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=docs) · **Catalog:** [gsdmods.com/scripts](https://gsdmods.com/scripts?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=footer-store)

### All Free Cortex Scripts

[`cortex-lib`](https://github.com/IEver3st/cortex-lib) · [`cortex-daily`](https://github.com/IEver3st/cortex-daily) · [`cortex-echo`](https://github.com/IEver3st/cortex-echo) · [`cortex-gunsmith`](https://github.com/IEver3st/cortex-gunsmith) · [`cortex-alpr`](https://github.com/IEver3st/cortex-alpr) · [`cortex-thrusters`](https://github.com/IEver3st/cortex-thrusters) · [`cortex-pause`](https://github.com/IEver3st/cortex-pause) · [`cortex-admin`](https://github.com/IEver3st/cortex-admin-releases) · [`cortex-drone`](https://github.com/IEver3st/cortex-drone) · [`cortex-droneraces`](https://github.com/IEver3st/cortex-droneraces) · [`cortex-megaphone`](https://github.com/IEver3st/cortex-megaphone) · [`cortex-newspaper`](https://github.com/IEver3st/cortex-newspaper) · [`cortex-minigames`](https://github.com/IEver3st/cortex-minigames) · [`cortex-atmrobbery`](https://github.com/IEver3st/cortex-atmrobbery) · [`cortex-vendrobbery`](https://github.com/IEver3st/cortex-vendrobbery) · [Cortex Dispatch (Free)](https://gsdmods.com/scripts/cortex-dispatch?utm_source=github&utm_medium=social&utm_campaign=cortex-daily&utm_content=free-dispatch)
