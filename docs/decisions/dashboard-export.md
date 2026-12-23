# Transactions on the owner's own dashboard (decision record)

**Status: decided by the owner (2026-12-23), for personal builds only:** builds the owner makes
on their own Mac and installs from Xcode. No build that anyone else can install has this. The
document and the endpoint below are a contract with the dashboard, whose code is in another
repository. Every example is synthetic, and `dashboard.example.com` stands for the real
address, which never goes into this repository.

## Why

The owner keeps a small finance dashboard on a server of their own and wants income and
spending on it. Hasala already has every payment, sorted. The only way out was Export your data
in Profile: a CSV file, by hand, every time.

## What was decided

- **The iPhone sends its sorted transactions straight to the dashboard.** Hasala's server
  takes no part in it.
- **Every send is the whole list,** and replaces the one before.
- **The dashboard's address is part of the build,** not a setting in the app. A build without
  an address has no link at all: no row in Profile, no page, no key and no request.
- **The dashboard keeps the first key it accepts** and refuses every other. Nobody types or
  copies a secret.
- **It is off until the owner turns it on** in Profile. Turning it off deletes the copy on the
  dashboard.

## Why it is built this way

**The phone sends, not the server.** `hasalad` holds sealed frames and no key that opens them.
A server that could send transactions would first have to read them, and that would end the
promise every account relies on, for the sake of one dashboard. The phone has the opened
ledger and the rules behind Hasala's own totals (`Spending`, `InsightsEngine`), so what counts
as spending is decided once, in Hasala, and the dashboard only adds up. The price is that it
sends only while Hasala is open.

**The whole list, not the changes.** Old lines keep changing: a rule files last month's
payments again, a refund finds its purchase, an exchange rate arrives, a row is archived or
leaves Review. Sending only changes would need an id on every line, an agreed order, and a way
to catch up after a lost answer. With the whole list there is nothing to merge. The next send
puts right whatever the last one got wrong, the dashboard never keeps a line that Hasala no
longer has, and no id leaves the phone.

**An address in the build, not in a setting.** A field for it would give every copy of Hasala a
way to send readable transactions to any server. Someone holding an unlocked iPhone could use
it, and so could someone who talks its owner into pasting an address. This way the choice is
made on the Mac that builds the app, and a release has nowhere to send.

**The first key pairs.** The dashboard lets in only the owner's own devices, and checks that
before it looks at a key. So the key is not what keeps the figures private: every device that
gets in can read the page. The key stops another of those devices, or another install of
Hasala, from replacing or deleting the figures. If one of them sends first, this iPhone gets
409 and says so, and the pairing has to be reset on the dashboard. **This is enough only while
nobody else can reach the dashboard.**

## The document

One JSON object in UTF-8. The app writes it on one line, with sorted keys, no spaces, slashes
as they are and no newline at the end. The line breaks here are for reading:

```
{"currency":"AED","format":"hasala.transactions","notCounted":1,"sentAt":"2026-12-23T18:30:00Z",
 "transactions":[{"account":"Example Bank card","amount":34215,"category":"Groceries",
 "date":"2026-12-01","kind":"spending","merchant":"Example Shop"}],"version":1,"waiting":3}
```

| Field | What it is |
| --- | --- |
| `format` | Always `hasala.transactions`. |
| `version` | `1`. |
| `sentAt` | When the phone made the list: UTC, whole seconds, `Z`. |
| `currency` | Hasala's home currency, three capital letters. Every amount is in it. |
| `waiting` | How many rows wait in Review, also the ones skipped for today. None of them is in the list. Sample rows are not counted. |
| `notCounted` | How many sorted rows are missing from the list, whole or in part, only because they have no exchange rate yet. |
| `transactions` | The lines, oldest first, 100,000 at most. |

Each line has these fields:

| Field | What it is |
| --- | --- |
| `date` | The day of the payment as Hasala shows it (UAE time), `yyyy-MM-dd`. |
| `kind` | `income`, `spending` or `project`; see below. |
| `amount` | Whole fils (hundredths of `currency`), never a float. `34215` is 342.15. |
| `merchant` | The merchant's name as Hasala shows it, or `Unknown merchant`. |
| `category` | The category's name, or `Uncategorized`. The app always sends one; the reader also accepts none. |
| `account` | The account's short name. Absent when the row has no account, or when its name is only a number. |

The reader refuses a name that is blank or longer than 500 UTF-16 units, a day that does not
exist, a negative count, and a number that JavaScript cannot hold exactly. The app cuts longer
names.

| `kind` | Which rows | `amount` |
| --- | --- | --- |
| `income` | Money in, filed in an income category. | Positive. |
| `spending` | What Hasala counts as spending. | Positive. A refund is negative, in the month it arrived. |
| `project` | Spending in a project that is kept out of the plan. Hasala leaves it out of its own total, so the dashboard does too, and says how much it is. | As `spending`. |

- A split payment gives one line for each part. An amount of zero gives none.
- **The totals match Insights once Review is empty.** Insights counts a payment that still
  waits in Review. The list leaves it out and counts it in `waiting`.
- **No long numbers in a merchant's or an account's name.** Whatever stands between two words
  is taken out if it holds four digits or more, also in groups or behind a mask (`···`, `***`,
  `XXX`), because it can be a card or an account number. Everything else in a name is sent as
  it is: a category the owner made carries the words they typed, a payment to a person can
  carry that person's name, and a merchant that Hasala does not know keeps the bank's words,
  which can hold the branch, the mall or the city.
- **Never sent:** ids, notes, card digits, the original amount of a payment in another
  currency, anything else from an email or a text, budgets, bills, balances and investments.
  Also no line for a sample row, an archived row, a transfer, the second copy of one payment,
  an excluded category, or money moved to savings. Nor for the few rows that Insights counts
  as neither spending nor income, so that the totals agree: money out in an income category,
  money in whose category was deleted and that is no refund, and a part of a split whose
  category was deleted.

**A change to the format is a change on both sides and raises `version`.** The reader is
`scripts/hasala-format.js` in the dashboard's repository. It accepts one version and refuses
any other with 422. It drops a field it does not know without a word, so a new field under
version 1 would just be lost. Update the dashboard first, so that it reads the old and the new
version, and then make a new personal build. One synthetic document is a test on both sides:
the app must write exactly those bytes, and the dashboard must read them. `DashboardCopy` tells
the owner what is sent before they turn the link on, so it changes with the format.

## The endpoint

`PUT` and `DELETE` on `/hasala.json` at the build's address, over HTTPS.

| | `PUT` | `DELETE` |
| --- | --- | --- |
| Headers | `Authorization: Bearer <key>`, `Content-Type: application/json` | `Authorization: Bearer <key>` |
| Body | The document, 8 MiB at most | None |
| Effect | Replaces the list. The first one also pairs the key. | Deletes the list and the pairing. While nothing is paired, any well-formed key may do it. With nothing there it succeeds too. |

The key is 32 random bytes in base64url without padding: 43 characters. The dashboard keeps
only its SHA-256.

The dashboard checks in this order, and only then saves. So a refused document neither pairs
nor replaces anything.

| Status | Why | What the app makes of it |
| --- | --- | --- |
| 403 | This device may not open the dashboard. | `notAllowed` |
| 401 | The key is missing or malformed. | `notAllowed` |
| 409 | The dashboard is paired with another key. Not 401 or 403, because a proxy in front can answer those too. | `otherKey` |
| 415 | The body is not `application/json`. | `notUnderstood` |
| 413 | The body is larger than 8 MiB. | `notUnderstood` |
| 422 | The document is not accepted. The body of the answer says why, and never quotes a transaction. | `notUnderstood` |
| 500 | The dashboard could not save it. | `dashboardFailed` |
| 204 | Done. No body. | Success |

- The app also reads 400, 404 and 405 as `notUnderstood`, no answer as `noAnswer`, and any
  other status as `dashboardFailed`. Only 204 is success: a proxy's sign-in page is a 200. The
  app reads no body.
- Requests that write run one after the other. A `DELETE` sent after a `PUT` always wins, and
  two first sends cannot both pair.
- `OPTIONS` is 405 and no answer carries a CORS header. The methods, `Authorization` and the
  JSON type each make a browser ask first, so no website can write from an allowed device.
- `GET` and `HEAD` give the page its figures, to allowed devices, without the key.
- The app's request goes to that one address, and every redirect is refused. The session is
  ephemeral, with no cookies, cache or stored credentials. It gives up after 30 seconds without
  an answer, and after two minutes in any case. Apart from the headers above, it sends
  `User-Agent: Hasala` and `Accept-Language: en`. Nothing logs a request, an address or a key,
  and no error carries them.
- **The list is not sealed.** HTTPS protects it on the way. The dashboard, and any proxy in
  front of it, can read it.

## When it sends

- **Turn on** sends at once. The link stays on only if the dashboard took the list.
- **By itself,** if what it would send is not what the dashboard took last:
  - after a sync while Hasala is open, 15 minutes or more after the last attempt. A relaunch
    counts from the last send that worked.
  - when Hasala leaves the screen, whenever the last send was. A send or a delete that is
    under way ends first. iOS gives an app about half a minute for this.
- **After a send that failed,** Hasala does not know what the dashboard holds, so the next one
  goes out by itself even if nothing changes until then.
- **Send now** always sends.
- **Never** a list with no lines, which would empty the dashboard, and never before the ledger
  has been read.

Between launches this iPhone remembers the host, whether the link is on or left a copy behind,
the last failure, and the time, the two counts and a SHA-256 of the last list (without
`sentAt`). It remembers no transaction there, and the key is in the Keychain. A build with
another host name starts with the link off, and the copy at the old one stays. Another port on
the same host leaves it on: press **Send now**.

## The key and the copy

| What happens | This iPhone's key | The copy on the dashboard |
| --- | --- | --- |
| The first send | Made just before it. In the Keychain, on this device only, never synced. | Paired with this key |
| An answer is lost | Kept: the dashboard may be paired with it already | Old or new. The next send puts it right. If it was the first send, the link stays off although a copy may be there: turn it on again. |
| Turn off | Deleted, once the dashboard says the copy is gone, or that it knows another key (409): then another install's first send has replaced the copy | Deleted, with the pairing. If the dashboard cannot be reached, the link is off all the same, and Hasala says that a copy is left and offers to try again. |
| Sign out, or delete the Hasala account | Kept, and the link is off | Stays. Turning the link on again uses the same key. |
| Remove this iPhone's data, or delete the app and install it again | Gone | Stays, paired with the old key |
| The iPhone is lost or replaced | On the old iPhone only | Stays, paired with the old key |

After either of the last two, the dashboard answers a new key with 409 until its pairing is
reset there. Its own README says how. For a lost iPhone, first stop the dashboard from letting
it in, or it could pair again. If the old iPhone is still at hand, turn the link off there
first: that takes the pairing away, and no reset is needed. **If the copy has to go, turn the
link off first:** nothing else in Hasala deletes it.

## Why no release has it

`HASALA_DASHBOARD_URL` is empty in `ios/Config/Shared.xcconfig`. The last line of that file
reads `ios/Config/Local.xcconfig` if there is one. `.gitignore` names that file, and it exists
only on the owner's Mac. Info.plist carries the value as `HasalaDashboardURL`, and
`BuildInfo.dashboardURL` takes only an https address with a host, a port if it needs one, and
nothing after that. Without one, `AppModel.dashboard` is nil, and the row and the page do not
exist.

Two guards hold even on a Mac that has a `Local.xcconfig`:

1. `ios/scripts/archive.sh` passes `HASALA_DASHBOARD_URL=""` to `xcodebuild archive`. A setting
   on the command line wins over every file.
2. `ios/scripts/inspect-ipa.sh` fails unless `HasalaDashboardURL` is empty or absent in the
   exported .ipa, and `upload.sh` uploads only an .ipa that passed.

`DashboardAddressTests` holds the repository's own settings to no address. It skips that check
where a `Local.xcconfig` exists. What none of them covers:

- **An archive made in Xcode** (Product › Archive). It goes through neither script. Never send
  one to anybody.
- **The address can be read in a personal build's Info.plist.** Never give that build away.
- **No check finds the address in a commit,** because the check would have to name it. Write it
  in `Local.xcconfig` and nowhere else.

## A personal build

On the owner's Mac, in this order:

1. **Get the newest `main`,** with no changes of your own. Release builds come only from
   `main`, so this code is never older than the app on the iPhone. Older code can stop its
   sync ([Older builds](investments.md#older-builds)).
2. **Ask the server what it takes:** `curl -s https://api.hasala.app/api/v1/meta`.
   `op_version_ceiling` must not be below `SchemaVersion.author`
   (`ios/HasalaCore/Sources/HasalaCore/Wire/Op.swift`); if it is, deploy `hasalad` first
   ([op-version-ceiling.md](op-version-ceiling.md)). `archive.sh` checks this for a release,
   and Xcode does not.
3. **Create `ios/Config/Local.xcconfig`.** Before the first time, make the whole clone ignore
   it. `.gitignore` does so only from this change on: on an older branch, `git add -A` would
   take the file in, with the address:

   ```sh
   echo /ios/Config/Local.xcconfig >> "$(git rev-parse --git-path info/exclude)"
   ```

   Then write the file. `//` starts a comment in it, so the slashes are written as `$(SLASH)`:

   ```sh
   {
     echo 'HASALA_DASHBOARD_URL = https:$(SLASH)$(SLASH)dashboard.example.com'
     echo "CURRENT_PROJECT_VERSION = $(ios/scripts/build_number.sh "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
   } > ios/Config/Local.xcconfig
   ```

   The second line gives the app and its widgets a number like a release's. Without it every
   build made in Xcode has the number 1. After the server has refused an upload, Hasala tries
   again only in a build with another number (`resumeAfterLatch` in `Sync/SyncEngine.swift`), so
   its sync could stop for good. And a server that sets `min_ios_build` answers 426 to such a
   build (`server/internal/api/clientgate.go`), which then shows "Update Hasala".

   Put nothing else in the file. `archive.sh` looks for `MARKETING_VERSION` in every file in
   `ios/Config` and stops if it finds a second one.
4. **Make a scheme that runs Release.** In Xcode, duplicate the `Hasala` scheme, clear Shared
   for the copy, and set the build configuration of its Run action to Release. `Hasala` itself
   runs Debug with the Maya mock. Do not edit it: it is a file in this repository, and
   `archive.sh` stops when one has changed. The copy is yours alone, and stays for next time.
5. **Run it on the iPhone, over the app that is there.** First turn off Automatic Updates for
   Hasala in the TestFlight app. Otherwise a TestFlight build can take this one's place, even
   the one that is there now. Do not delete Hasala from the iPhone. The iPhone needs Developer
   Mode (Settings › Privacy & Security), and Xcode needs an account in the project's team.
6. **Turn the link on:** Profile › Dashboard › Turn on. The dashboard has to let this iPhone in:
   open its address in Safari first. The last line of Profile tells the two builds apart: a
   personal build says `unset` where a TestFlight build names its commit.

For every new version, do steps 1, 2 and 5 again, and write the file of step 3 again: it needs
a new number.

**What stays.** The ledger, the sign-in, the linked mailboxes, the settings and the Keychain.
The bundle id (`app.hasala.ios`), the team and the Keychain group are the same, so for iOS this
is an update, and an update keeps the app's `Library`
([TN2285](https://developer.apple.com/library/archive/technotes/tn2285/_index.html)), where the
ledger is. Deleting the app first is not the same: its data goes, and the next install then
deletes the keys too (`InstallCheck`).

**What changes.**

- There is one Hasala on the iPhone. The personal build replaces the TestFlight app, and new
  versions come from the Mac.
- Its signing profile expires, typically within a year
  ([TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)).
  Then the app does not open until it is built again.
- A Mac that the iPhone trusts can attach a debugger to it and copy its files.
- Wakes come through Apple's development push service. The app picks it by itself
  (`APNsEnvironment`), and `hasalad` allows both unless the host says otherwise.

**A later TestFlight update takes the link away again, but not the dashboard's copy,** which
stays and gets older. This iPhone keeps the key and remembers that the link was on, so the next
personal build carries on. To have the copy deleted, turn the link off before the update. Never
install a TestFlight build that is older than the personal build: see step 1.

**Not tried on an iPhone yet.** The steps were checked against the project files and Apple's
documentation. Two points are open: that iOS takes a build from Xcode over the TestFlight app
without a question, and that TestFlight leaves it alone with Automatic Updates off.

## Before anyone else gets it

Everything Hasala promises is still true, because nobody else can have a build with this. The
first build that somebody else can have ends that, so all of this has to change before it goes
out:

1. **This decision.** An address that a person enters needs an answer to the reasons above, and
   so does pairing at first use: their dashboard may be open to more than their own devices.
2. **`docs/legal/privacy.md`.** These sentences stop being true:

   | Section | Sentence |
   | --- | --- |
   | The short version; Encryption in plain words | "Your transactions, amounts, merchants, categories, budgets, bills, rules and investments are encrypted on your iPhone before they leave it." |
   | What stays on your iPhone | "Some things never leave your iPhone. Others leave only in sealed form." |
   | Leaves your iPhone only in sealed form | "Before anything in them leaves your iPhone, it is encrypted with keys only your devices hold." |
   | Limited Use (and Outlook, which points to it) | "Otherwise it isn't transferred at all. The raw emails stay on your iPhone, and the details drawn from them leave only as sealed data our server can't open." |
   | Bank texts › How it works | "No text, sender or detail from a text leaves your iPhone, except as sealed data our server can't open. The only exception is a merchant name, and only if you turn on Cloud suggestions." |
   | Encryption in plain words | "the data is sealed on your iPhone and opened only on your devices" |
   | Cloud suggestions | "If you'd rather nothing about your payments leaves your iPhone, leave Cloud suggestions off; everything else in Hasala works the same." |

   It also has to say what is sent and where, that the person turns it on themselves, who can
   read it there, and that the copy outlives the Hasala account.
3. **Google's Limited Use rules.** Payments read from Gmail would go to somebody's server. Read
   the Google API Services User Data Policy again for that, as
   [cloud-suggestions.md](cloud-suggestions.md#checks-before-building) did for merchant names.
4. **The other pages that say the same.** `docs/legal/security.md` (Your data is sealed before
   it syncs, and What the design doesn't protect against), `docs/legal/support.md` (Can you see
   my transactions?), and the website: How it works on the home page, How privacy works,
   `web/src/data/site.ts` and `web/src/data/llms.ts`.
5. **The app's own words:** `WelcomeViews`, `WhoCanSeeSheet`, `BankTextsContracts`
   (`keepsDetail`) and the last line of Profile.
6. **Apple.** Answer App Store Connect's privacy questions again, and check
   `ios/Hasala/PrivacyInfo.xcprivacy` and the list that `inspect-ipa.sh` compares it with.
7. **The guards.** `archive.sh`, `inspect-ipa.sh` and `DashboardAddressTests` stand in the way
   of such a build today. Change them on purpose, in the same change as the pages above.

## Known limits

- **One iPhone sends.** Another iPhone on the same account has its own key and gets 409.
- **The dashboard shows the last send,** and the page there says when that was. If it cannot be
  reached when Hasala leaves the screen, what was sorted goes out the next time Hasala is
  opened, or with **Send now**.
- **8 MiB is about 60,000 lines** of the length above. A longer ledger is refused with 413.

## Not built

- A field for the address, or more than one dashboard.
- Sends after a push or a background refresh, while Hasala is closed.
- Budgets, bills, balances or investments on the dashboard.
- Anything that comes back: the dashboard cannot change Hasala.

## Where the code is

| Part | Files |
| --- | --- |
| The document | `ios/HasalaKit/Sources/HasalaModels/Engines/DashboardExport.swift` |
| The link, its state and its failures | `ios/Hasala/Features/Profile/DashboardLinking.swift` |
| Sending and pairing | `ios/Hasala/Live/Dashboard/` (`LiveDashboardLink`, `DashboardTransport`), started by `BootController`; the key is `SecretItem.dashboardKey` |
| The page and its words | `ios/Hasala/Features/Profile/DashboardPage.swift` (`DashboardCopy`) |
| The address | `ios/Config/Shared.xcconfig`, `ios/Hasala/Info.plist`, `BuildInfo.dashboardURL` |
| The guards | `ios/scripts/archive.sh`, `ios/scripts/inspect-ipa.sh` |
| Tests | `DashboardExportTests` (HasalaKit), `DashboardLinkTests` and `DashboardAddressTests` (HasalaTests) |
