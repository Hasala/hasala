# Investments (decision record)

**Status: built on the `investments` branch (2026-12-20), waiting for the owner's review and
the merge to `main`.** The build contract and two review rounds made these decisions. Where a
later round changed an earlier one, this record gives the later one. It was checked against
the final code before the owner's review. Every example is synthetic.

## Why

Hasala had no place for shares, funds, a stake in a startup or a private company. The
Investments page answers one question first: what are my investments worth, and am I up or
down?

## What was decided

- **A pushed page, Investments,** reached from Profile and from a Home widget. It is on the
  Release surface, not behind `BuildSurface`. It has a hero (worth today, what you put in,
  the worth bar, one verdict line, one optional note), a "Where it is" split (Type, Place,
  Pricing), holdings grouped by type, a page for each holding, and add flows for a listed
  share or fund, a startup (SAFE or note), a private company and something else.
- **Every worth says how it was priced:** by a broker statement, or set by you (a price, a
  value, or at cost). A holding you value yourself that has not been checked for 180 days
  raises the note.
- **Interactive Brokers, read-only,** through its Flex Web Service, straight from the phone.
  One connection in this build.
- Investments are not counted in net worth, on the Accounts screen or in Export
  transactions.

## Three op kinds at schema 4

`holding_set`, `holding_event` and `broker_statement`, appended to `OpType` in that order.
`SchemaVersion` stays 4 and `OpVersionCeiling` is untouched, as for
`merchant_category_rejected` ([sorting-rework.md](sorting-rework.md#old-rejections)). All
three are parent-free, `minVersion` 4 and `travelsAlone`.

- `holding_set`, keyed by `id`, last in log order wins: name, kind (`listed`, `startup`,
  `private`, `other`, `cash`), currency, place, symbol and market (listed only), instrument,
  `cap_minor` and `discount_bp` (SAFE or note only), note, and `active`. `active: false`
  takes the holding out of every total; its events stay.
- `holding_event`, keyed by `id`, last wins: holding, `on`, kind (`buy`, `sell`, `mark`,
  `convert`, `payout`, `writeoff`), `units_micro`, `amount_minor`, `price_micro`,
  `value_minor`, note and `void`. An event for an unknown holding is ignored with
  `unknown_entity`. An event id that comes back under another holding is a payload error.
- `broker_statement`, one live statement per `connection`: id, connection, broker (`ibkr`),
  label, `as_of`, base currency, up to 60 positions (`k` key, `s` symbol, `n` name, `m`
  market, `a` asset, `c` currency, `u` units, `p` price, `b` cost), up to 20 cash rows (`c`,
  `m`) and `removed`. The op stays under the 8 KiB cap; the app trims before it writes.

No account identifier of any kind goes into an op, not even a masked one.

Core validates and stores, and holds no investment maths. The fold is
`Replay/V4/Investments.swift`, the projection is schema 15 (`holding`, `holding_event`,
`broker_statement`, `broker_position`, `broker_cash`) and the golden is
`conformance/swift/fold-v4-investments.json`. The maths lives in the Kit
(`HasalaModels/Engines/InvestmentsEngine.swift`).

## Fixed point

- `*_minor` is hundredths of the currency, in every currency (the house rule).
- `*_micro` is millionths: `units_micro` of one unit, `price_micro` of one major unit of the
  currency.
- Worth in minor units is `units_micro × price_micro / 10^10`, rounded half up, in `Int128`.
- Values travel as decimal-integer strings, like money. No `Double`, `Float` or `Decimal`
  anywhere, parsing and formatting included. `FlexDecimal` turns the broker's decimal strings
  into fixed point exactly, half up when they carry more digits.

**Limit (BROKER-19).** A price with six decimals cannot always give back the broker's own
value: worth is within units × 0.0000005 of the broker's figure. A bond of face 1,000,000 at
99.12345 is priced 0.991235 and worth 991,235.00, against the broker's 991,234.50.
2,500,000 units at 0.00012345 are priced 0.000123 and worth 307.50, against 308.625. The gap
matters only for very large unit counts. No code change.

## Dates

- `holding_event.on` accepts 1900-01-01 to 2099-12-31. A purchase can predate 2000, and the
  range ships with the kind, so it was widened before the first build. CoreTime has a second,
  explicit wire reader for this one field, used by the fold, the author, the projection
  reader and the app mapper.
- Every other date keeps the 2000 to 2099 rule, `broker_statement.as_of` included. The author
  refuses an `as_of` outside it, or later than tomorrow, with `.refused` before `build()`.
- The Kit refuses event dates outside 1900 to 2099 and dates in the future, with a sentence
  the form shows. Event date pickers run from 1 Jan 1900 to today.

## Statement rules

- **Removal is final.** A statement with `removed: true` replaces whatever is kept for its
  connection, whatever its `as_of`. From then on every statement for that connection is
  ignored, silently. There is no anomaly, because an anomaly kind outside the invariant list
  would stop sync on every phone that folds the log. Reconnecting uses a new connection id.
  Among live statements, the greatest (`as_of`, log position) wins. With plain "greatest
  wins", a removal could be lost to, or undone by, a statement another phone wrote at about
  the same time.
- A removal carries no positions and no cash.
- `k` is 1 to 40 bytes of printable ASCII (0x20 to 0x7E), with no space at either end. `s`
  and `m` have no space at either end. Two positions with the same `k`, or two cash rows with
  the same `c`, compared byte for byte, are a payload error. Bytes, not Unicode equality, so
  that two phones cannot fold one op differently. In the app, a broker key that is too long,
  outside that grammar, starts with "cash:" or is taken already becomes the first 28 bytes of
  its printable ASCII, "~" and the first 11 hex digits of its SHA-256.
- The author refuses everything the fold refuses, with `.refused` at the call and nothing
  added. The Kit (`standingStatements`, `InvestmentsEdit.apply`) follows the same rules, so
  the screen and the fold agree.
- **Known cost.** A removal written offline wins whenever that phone next syncs, even weeks
  later, and a phone that was refreshing the connection then drops its token.

## Manual holdings

A manual holding's events, voided ones left out, fold in (`on`, order, id) order. The holding
keeps its units, its cost (what is still put in), what it made on sales, whether it counts
units, at most one current fact, and a status: open, sold (not final), paid out (final) or
written off (final).

- A **price fact** comes from a price mark, or a convert with a price. Worth is units × price.
- A **trade fact** comes from a buy or a sell that carries units and a positive amount. The
  price is that trade's amount ÷ units, kept as a fraction and never rounded, so one buy alone
  is worth exactly what was paid.
- A **value fact** comes from a value mark. Worth is the value, never below zero.

A new fact replaces the current one. A sell that brings the units to zero closes the holding
as sold, and a later buy opens it again. A payout or a write-off is final: later entries are
listed, not counted. With no fact, a holding is worth its cost ("At cost"). The rule for each
event is in `InvestmentsEngine` and its tests.

## What leaves the phone

Only the phone's own call to Interactive Brokers. Our server never contacts it and never sees
the token or the report.

- **The call.** `GET https://ndcdyn.interactivebrokers.com/AccountManagement/FlexWebService/SendRequest`,
  then `GetStatement` with the reference code it returns, polled at most 8 times, 3 seconds
  apart: at most 9 requests for one fetch. The token travels as the query parameter `t`, the
  only way Interactive Brokers documents. One fixed host, every redirect refused, an
  ephemeral session with no cookies, cache or stored credentials, and the headers
  `User-Agent: Hasala` and `Accept-Language: en`. Nothing logs a request, an address or a
  token, and no error carries text Interactive Brokers sent.
- **The token and the Query ID** are two Keychain items for each connection
  (`app.hasala.flex.token`, `app.hasala.flex.query`): readable after first unlock, on this
  device only, never synced. Remove, sign-out, erasing this iPhone's data and account deletion
  delete them (`Secrets.wipeAccount` deletes every broker pair on the device). They are in
  `allServices`, so a fresh install deletes any left behind on its first run.
- **The report** names the account and can name the holder. It is parsed off the main actor,
  and only the mapped statement is kept. The account ID and the holder's name never go into an
  op, a log line or a fixture. Tests use invented positions and the account ID `U0000000`.
- **Fences.** `TestFenceTheSource` (`server/cmd/hasalad/fence_test.go`) fails if a string
  literal in the server names `interactivebrokers.com`. `scripts/check-leaks.sh` fails, in
  tracked and untracked files, on an `accountId` of one or two letters and five or more digits
  unless the digits are all zeros, and on a Flex address whose `t=` value is 12 or more digits
  that are not all the same. It prints file names only, never what matched.

## The connector

- **One connection.** Its id is the live `ibkr` statement's connection in the ledger, else a
  new one (`bc_…`). This keeps a second phone from adding the same account twice.
- **Two phones that connected before syncing** leave two live connections for one account,
  and every figure counts twice. With more than one live `ibkr` connection, every phone keeps
  the one whose id sorts first byte for byte. A phone with a token under another id moves its
  two secrets to the kept id and removes its own connection. Every phone reads the same ids,
  so they agree.
- **Connect** trims both values, fetches once and parses those same bytes. It stores the
  secrets and imports only on success.
- **Never two fetches within 60 seconds,** counted only after a fetch that got past
  SendRequest: one fetch can use 9 of the 10 requests a minute that Interactive Brokers
  allows. When it must wait, the sheet says "Waiting a minute for Interactive Brokers".
- **Refresh** runs when the app becomes active and the last success is 12 hours old or more,
  and on Refresh now. After a stop failure (token expired or invalid, refused, query invalid,
  IP restriction), no automatic refresh runs until the person connects again. A failed write
  after a fetch does not count as a successful sync.
- **Interactive Brokers' codes.** Retry later: 1001, 1004 to 1009, 1018 (rate limit), 1019
  (still generating) and 1021. Stop: 1012 (token expired), 1013 (IP restriction), 1014 (query
  invalid), 1015 and 1020 (token invalid), and 1003, 1010, 1011, 1016, 1017 and 1025 as one
  error, `refused`. Answers over 16 MiB and tags over 16 KiB are refused.
- **Mapping a report to a statement.** Positions with zero units, and cash and forex rows, are
  dropped. Futures, CFDs (CFD, FXCFD) and futures-style options (FSOPT, FSFOP) are left out and
  counted: futures settle their gains and losses into cash, which the cash rows show, and a
  CFD's notional is not its worth. At most 59 positions, ranked by absolute worth in base
  terms, plus one row `other` ("N other holdings") for the rest. A negative sum is written as
  units −1 and the sum as a positive price, and trimming again merges into that one row. A
  position that cannot be put in base terms is always kept. Zero cash rows are dropped. More
  than 20 cash rows, or an `as_of` later than tomorrow, make the report unreadable. A
  statement identical to the live one writes no op.
- **An unreadable report** names the missing field in Interactive Brokers' own words, with
  nothing from the statement: "The report has no Cost Basis Money. Add it to Open Positions
  in your Flex Query."
- **This iPhone and the others.** `sync.isConnected` means this iPhone holds a token. A phone
  that only received the statement by sync shows the holdings, never refreshes them and never
  shows an error for them. Remove (`disconnect()`) removes every live `ibkr` connection and
  deletes this iPhone's two secrets, and works when this iPhone holds no token. Another phone
  that holds one deletes it at its next launch or refresh.
- **Device facts.** The last sync time, the last failure and the left-out count live in
  `DevicePrefs` on this iPhone. Remove and sign-out clear them.

## Older builds

- Every investment op travels alone. A build without the three kinds sets aside each blob
  that holds one, lists it as unreadable and keeps syncing; it loses nothing else. When it
  updates, the cold fold reads those blobs again. The review checked this on `main`'s own
  code.
- **Going back halts sync (CORE-2).** An iPhone that has folded an investment op stores that
  row as folded. If a build without the three kinds is then installed on it (an earlier
  TestFlight build, or a `main` build on a phone that tried this branch), that build's fold
  print differs and it folds the stored log again. The row now reads as set aside, and its
  cold fold treats a row that goes from folded to set aside as an integrity failure
  (`cold_fold_disposition`). The person sees "Hasala stopped syncing" with "Some changes in
  your account don't fit together.", and nothing says that updating clears it. Their data is
  kept, and the newer build opens it again. Phones that never ran the new build are not
  affected. This is `main`'s own rule (`coldRefoldFoldedToSetAsideHalts`), so builds already
  out cannot change.
- **So:** no code change. Keep this branch off any phone that will go back to a `main` build
  on a real account. Do not hand testers an earlier TestFlight build once investment ops
  exist. If it happens anyway, installing the newer build again clears it.

## Known limits

- **A currency change on a holding with events (CORE-6).** Events carry no currency, and a
  later `holding_set` may change the holding's currency. The app refuses that change on one
  phone, but two phones can cross. One changes the currency of a holding whose only buy was
  voided; the other, not yet synced, adds a buy in the old currency. That amount is then read
  in the new currency. There is no fold rule: one on `holding_set` alone catches only one of
  the two orders. The fix is a currency on `holding_event`, at a later schema change.
- **Left-out counts stay on the phone that fetched (BROKER-17).** "N futures or CFD positions
  aren't counted." shows only on the iPhone that fetched the report. That iPhone keeps the
  count beside its last sync time, so the line survives a relaunch. Other devices cannot know
  the count, because the statement does not carry it. A later schema change could carry it.
- **The six-decimal price** (see [Fixed point](#fixed-point)).
- **The report is the last business day's close,** not a live price.

## Not built

- **A market price feed.** No affordable feed is licensed for showing prices to anyone but the
  subscriber, and ADX has none. Prices come from the broker's statement or from the person.
- Counting investments in net worth or on the Accounts screen.
- Home Screen (WidgetKit) widgets for investments. The in-app Home widget is built.
- Price history charts.
- Importing trades.
- Linking bank transfers to holdings.
- Holdings in Export transactions.
- A second connection, or another broker.

## The pages that say this

- `docs/legal/privacy.md`: the link, the token and the report, what is kept and for how long,
  Interactive Brokers among those who handle data, and what remains after deletion.
  `security.md`: the token in the request address, and what removing the link cannot cancel.
  `terms.md`: what Hasala reads and is not, and the brokerage account. `support.md`: how to
  link and remove it. The policy describes the link from the day it ships, so these pages must
  be live no later than the first build that has it.
- `CLAUDE.md`: the device-only broker rule, the blind-server rule and the code map.

## Where the code is

| Layer | Files |
| --- | --- |
| Wire, fold, author | `HasalaCore/Wire/Op.swift`, `Replay/V4/Investments.swift`, `Domain/Author/OpAuthor+Investments.swift` |
| Projection | `Projection/Schema.swift` (15), `Projector.swift`, `Projection/LedgerReader+Investments.swift` |
| Interactive Brokers | `HasalaCore/Brokers/` (`FlexDecimal`, `FlexStatement`, `FlexStatementParser`, `FlexClient`, `FlexLimits`, `URLSessionFlexTransport`); the Keychain items in `Store/SecretStore.swift` |
| Kit | `HasalaModels/FixedPoint.swift`, `Ledger/Investments.swift`, `InvestmentsEdit.swift`, `Engines/InvestmentsEngine.swift` |
| App | `Features/Investments/`, `Live/Brokers/` (`LiveBrokerConnector`, `FlexImport`, `BrokerStatementFit`), `Live/Ledger/LedgerEditAuthor+Investments.swift`, `LedgerStateMapper+Investments.swift` |
