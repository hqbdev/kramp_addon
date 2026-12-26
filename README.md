# Kramp

**Is this mining route actually worth it?** Kramp is a small window that counts everything you mine, values it at your auction house prices, and compares each run to your usual one.

Made for WoW Forever. It's set up for late-game mining, but tracks lower-level ores too.

## Quick start

1. Install Kramp. If you want gold values, also install **Auctionator** and scan the auction house once.
2. Log in on a character with Mining. The Kramp window appears on your screen.
3. Mine a node. The session starts by itself.
4. Type `/kramp` to choose your items, change the size, or lock or hide the window.

## The main window

### Buttons at the top

- **Padlock:** locks the window so you can't move or resize it by accident
- **II / >:** pauses or resumes the session. Nothing is counted while you have it paused.
- **Round arrow:** starts a new session
- **x:** hides the window. Type `/kramp` and tick **Show window** to bring it back.

The clock next to them is green while the session is running and grey when it's paused.

Below them are the **Mining** and **Smelting** tabs. Click one to switch. To their right are the **gear** (settings) and the **note** (report).

Drag the window to move it. Drag its bottom right corner to resize it.

### Mining tab

- **Big tiles:** the items you care about most, with the amount mined and the amount per hour
- **Small icons:** everything else you mined this session
- **Bottom lines:** nodes mined, nodes per hour, ~profit and ~hourly profit

Hover over an item for its price, the amount per node and your usual rate. Hover over the bottom lines to see which nodes you mined.

**Right-click any item** to add it to the big tiles or take it off.

### What the arrows mean

- **Green, pointing up:** better than your usual session
- **Red, pointing down:** worse than your usual session
- **No arrow:** the same as usual, or not enough to compare with yet

"Usual" is the median of your saved sessions, so one amazing or terrible run doesn't throw it off. Arrows need at least one saved session and appear after 2 minutes of mining. The big tiles are only compared with sessions where you mined some of the same kinds of nodes.

### Smelting tab

Shows every bar you can make from the ore you mined this session.

- **Green +:** the bars sell for more than the ore, and by how much
- **Red -:** you earn more by selling the ore
- **"needs 275":** your Mining skill is too low for that bar

The bottom line shows the most you can gain by smelting only what pays off. Scroll with the mouse wheel if the list is long. Hover over a bar for the ore it uses and any coal you need to buy.

## Settings

Type `/kramp` or click the gear icon.

- **Show window** and **Lock window**
- **- / +:** makes the main window smaller or bigger
- **Report**, **New session** and **Move to middle**
- **Item list:** click an item to add it to the big tiles, and click it again to remove it. You can choose up to 8, and the numbers show their order. **Default items** brings back Thorium Ore, Arcane Crystal, Dense Stone and Pitchblende.

## The report

Click the note icon or type `/kramp report`. The six boxes at the top show your totals, your median and best hourly profit, and more. Switch pages with the **Sessions** and **Zones** tabs.

On both pages:

- **Click a column header** to sort by it, and click again to reverse the order
- **Click a row** to see everything you mined there at the bottom
- **Use the mouse wheel** if there are more than 12 rows
- **Press Escape** to close the report

### Sessions page

One row for each saved session, with its date, location, time, nodes, items and profit. Your current session is always at the top. Click a session to see how each zone you visited did.

### Zones page: where should I mine?

Your zones ranked by hourly profit, with all your sessions added together.

- **Green:** your best zone, or close to it
- **Yellow:** about half as good as your best
- **Red:** far behind your best
- **Grey:** less than 30 minutes of mining there, which is too little to judge. These stay at the bottom when you sort by hourly profit, so one lucky Arcane Crystal can't put the wrong zone on top.

**Time**, **Sessions** and **Nodes** show how much mining is behind each number. The more there is, the more you can trust the ranking.

Time counts for the zone you were in, so searching a zone and finding nothing lowers its hourly profit. Time in cities and inns isn't counted for any zone.

## How sessions work

- A session **starts** at your first node.
- It **keeps running** until you pause it or a new one starts. Taking a break? Click **II**, so the break doesn't lower your hourly numbers. Click **>** when you continue, because nothing is counted while paused.
- When a session is saved, the time after your last node is left out.
- A **new session** starts when you mine or log in an hour or more after your last node, or when you click the round arrow.
- Sessions with **at least 5 minutes of mining** are saved. The last 200 are kept, for all characters on your account together.

## Commands

- `/kramp` - open the settings
- `/kramp toggle` - show or hide the window
- `/kramp report` - open the report
- `/kramp zones` - open the report on the Zones page
- `/kramp reset` - start a new session
- `/kramp pause` - pause or resume
- `/kramp lock` - lock or unlock the window
- `/kramp scale 1.2` - set the size, from 0.5 to 2.5
- `/kramp center` - move the window back to the middle

## Questions

**I don't see any gold values.**
Prices come from Auctionator. Install it and scan the auction house. Without it, everything else still works.

**How exact is the profit?**
It's an estimate from your last scan, with the auction house cut taken off. Deposits and the cost of coal are not included. Older sessions are valued at today's prices, so their value changes when you scan again.

**The window doesn't show up.**
It only appears on characters with Mining. If yours has it, type `/kramp` and check that **Show window** is ticked, then click **Move to middle**.

**My last run isn't in the report as a saved session.**
It's listed as **Current** until a new session starts. Runs with less than 5 minutes of mining aren't saved.

Found a bug or missing an ore? Leave a comment or open an issue on [GitHub](https://github.com/hqbdev/kramp_addon/issues).
