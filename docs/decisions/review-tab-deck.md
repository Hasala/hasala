# The Review tab is the deck (decision record)

**Status: DECIDED (owner, 2026-12-19).** This record changes parts of
[sorting-rework.md](sorting-rework.md). Where they disagree, this record holds.

## Why

The Review tab was a page: a count line, a Start card and the list of waiting payments. The
deck opened over it as a full-screen cover. The owner found the page in the way. Review is
for swiping, and the list of transactions belongs in Activity.

## What was decided

1. **The Review tab shows the deck directly.** A tap on the tab lands on the card stack,
   with the tab bar and the usual top bar (profile, hide amounts, search, notifications)
   still there. There is no Start card, no count line, no Close button and no full-screen
   cover. The row under the top bar holds the period, the position ("2 of 6") and the More
   menu.
2. **With nothing to sort, the deck shows its empty state** ("All caught up"), with See
   activity, and Show &lt;period&gt; when payments wait in other months.
3. **Activity is the list.** It lists every transaction of the chosen period, and its "To
   sort" filter lists the waiting ones. The list of waiting payments on the Review tab is
   gone, and with it the way to open the deck at one chosen payment.
4. **Every visit deals a fresh deck.** Coming back to the tab deals what waits now, from the
   top. While the tab stays open the deck keeps the cards it opened with, as before, with
   two exceptions: an empty deck that sorted nothing takes payments as they arrive, and a
   finished deck offers "Sort N more" when new ones arrived.
5. **What else the old page held:**
   - One row above the stack, the first that applies: the one-time Cloudflare AI ask (it
     opens the consent sheet), the mail import, mail Hasala couldn't read, texts it couldn't
     read.
   - The empty and finished states list all of them, and Paste a bank text.
   - The More menu holds the order (it was above the list), Paste a bank text and the
     unread mail and texts, beside Skip for now and About this alert.
6. **Home, the widgets and the notifications** that started a review now switch to the
   Review tab. A review "over all time" from a notification still uses that period for that
   deck only.

## Left in the code with no reader

`ReviewEngine.tabRow`, `ReviewEngine.months` and `ReviewTabRow` (HasalaKit
`Engines/ReviewTabRows.swift`) built the old list. Only tests read them now.
