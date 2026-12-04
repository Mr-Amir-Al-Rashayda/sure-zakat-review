# Zakat on recorded cash (method `PS-CASH-V2`)

A personal report in **Reports → Zakat** that works out Zakat on the cash a
user records in Sure, in **JOD**, across currencies, with each account's
share, the debts due on the date, a dated Nisab and the Hijri Hawl. Every
figure is explained, and the report recalculates after the ledger changes,
including backdated edits and CSV imports.

> **What the product claims.** "An estimate of Zakat based on the Palestinian
> official and independent sources cited for each rule, within the cases and
> assumptions shown." It is not a fatwa, not an official calculation, not
> approved by the Ministry of Awqaf, and not a clone of any Ministry
> calculator. Sure does not hold a current universal Nisab: the 23 Feb 2026
> announcement is used only for its own season, and every other date is an
> estimate from a dated gold price.

| | |
|---|---|
| Method | `PS-CASH-V2` (internal; shown only under **Calculation details**, stored with each report). Reports saved under `PS-CASH-V1` are converted on their next read (§10). |
| Research reference | [`PS_Sure_Zakat_Research_AR_v0.4.md`](PS_Sure_Zakat_Research_AR_v0.4.md), revision `PS-ZAKAT-SOURCES-0.4` (Arabic, unchanged). It stays the foundation for the Palestinian method and the limits of each rule; §1 below lists where V2 goes beyond its P0 scope. |
| Live-demo runbook | [`demo-runbook.md`](demo-runbook.md) |
| Branch base | `we-promise/sure@fc0565524` |

Section numbers (§) point into the research reference; rule codes (R01…) and
source codes (S03…) are its own.

---

## 1. What changed from the research's P0 scope

The upgrade brief set a new product direction. Each change below keeps the
research's rule and only widens what Sure reads or asks.

| Research P0 (§) | V2 | Why it is still within the rule |
|---|---|---|
| One currency only; mixed currencies blocked (§7.1, §13) | Every account keeps its own currency; each eligible amount is converted to **JOD** at a dated quote, summed unrounded, then compared and rounded once | Conversion is a separate, dated, traceable step (§4 below); a missing, stale or later-dated rate never counts, and never becomes 1 |
| The user enters the Nisab (§5.2) | Official publication when its own context covers the date; otherwise **85 g × a dated 24k gold price in JOD** from the Palestine Monetary Authority; or the user's sourced figure | R01/S05 define the Nisab by 85 g of gold. A gold-based figure is labelled an estimate and keeps the result an estimate (§5.2's "estimated Nisab" row) |
| The user enters the Gregorian date of the lunar anniversary (§6.2) | Sure computes it from the Hijri calendar (§6), with a ±2-day local correction and a correctable completion date | R02: lunar year. The calculation is one documented convention; sighting differences are corrected by the user |
| Full ownership confirmed for the whole report (§7.1) | A dated share per account: All mine / Partly mine (%) / None is mine / Not sure | §7.1 already points to a dated real share for partial ownership; sharing in Sure is never ownership |
| Restricted funds or mixed interest → review (§7.1) | The user may give the restricted or interest amount inside their own share; only that amount is left out | S21 separates principal from explicit interest; §7.1 separates money held in trust. Unknown or unresolved amounts still stop the result |
| One debt total typed by the user (§8.2) | Credit-card bills due and unpaid on the date are read from Sure; loans and other liabilities ask only for the installment that was due; the user can add other dated debts in any currency | R03/S04: only debt already due counts. Never a whole loan balance, a future payment or a paid bill (§7) |
| Report-wide re-confirmation after any change (§6.2, §10) | Confirmations are scoped: coverage and debts to the report date and accounts/debts they covered, a share to its date, the Hawl start to the balances it rested on | §6.2 asks to re-confirm "the affected fields"; V2 asks for exactly those |

---

## 2. Sources and who said what

| Body | Status | Used for |
|---|---|---|
| **Palestinian Dar al-Ifta** and the **Higher Fatwa Council** | Official Palestinian fatwa authority (S00) | Nisab valued in gold and the 2026 announcement (S03, S05); lunar Hawl, end-of-Hawl wealth and the 2.5% rate (S04, S06); due versus deferred debt (S04); explicit riba interest is not the owner's wealth (S21) |
| **Islamic Council for Fatwa in the Palestinian interior**, Fatwa Bank item 189 | An **independent** scholarly body (S15) | The cash Hawl rule: the two ends count, a dip keeps the due date, total depletion is the exception (R15) |
| Al-Tawalbeh (2021), IUG Journal (S20) | Academic study | A new Hawl starts when Nisab is reached again after total depletion |
| **Palestine Monetary Authority** (via Frankfurter) | Central bank; dated middle rates | Exchange rates into JOD and the JOD gold price (§4) — data, not a ruling |

The Ministry of Awqaf runs the Zakat fund and services (S01, S02); no
published Ministry algorithm was found, so none is claimed.

**The 2026 announcement (S03).** The Higher Fatwa Council decided on
12 Feb 2026; Dar al-Ifta published it on **23 Feb 2026** with Zakat al-Fitr
and fidya for Ramadan 1447. It adopted **7,000 JOD** (85 g × ≈83 JOD/g) and
allows adjustment as gold prices change. Publication date and applicability
are separate facts, and one announcement is not a figure for every date in
2026. Sure therefore treats it as applying from its publication to the end of
Ramadan 1447 (**23 Feb – 19 Mar 2026**) and shows it there as
"Palestinian Dar al-Ifta · 23 Feb 2026" with the official link. On every
other date the Nisab is estimated from gold. This window is a product
decision documented here, not a ruling.

---

## 3. What comes from Sure and what the user provides

| From Sure (read, never asked) | From the user (asked once, where it matters) |
|---|---|
| Which accounts are eligible: the user's own manual checking and savings accounts, in any currency, included in reports | Which eligible accounts are in the report (all are preselected on the first report; that is not a declaration) |
| Each account's trusted balance on the date (§8), with the date it comes from | Their share of each account, and from when it applies |
| Dated exchange rates and gold prices (§4) | Restricted funds and unseparated interest in their share: no / yes with the amount / not sure |
| Credit-card bills due and unpaid on the date (§7) | Whether a suggested debt is kept, left out or corrected; what was due on a loan; other debts due |
| The Hijri calendar and the anniversary (§6) | The Hawl start (Sure suggests one), whether all cash ever ran out, a local Hijri correction |
| Whether the records show the cash continuing through the year | That all their cash on the date is in the listed accounts; that the listed debts are all of them |

Nothing calculated is stored. There is no parallel ledger and no
"rebuild everything" button.

---

## 4. Currencies, quotes and the JOD conversion

**Direction.** Every rate means **1 unit of the source currency = rate JOD**.
JOD converts at exactly 1, without a quote. Amounts are converted after the
user's share and adjustments are applied in the account's own currency,
summed as `BigDecimal`, and rounded only for display.

**Sources** (`ZakatAssessment::RateSource`), in order:

1. Sure's Frankfurter provider narrowed to the **Palestine Monetary
   Authority** dataset (`frankfurter:PMA`, middle rates,
   [pma.ps](https://www.pma.ps/currency-exchange-rates)). Each answer carries
   the date PMA published it. PMA also publishes gold (XAU, one troy ounce of
   fine gold) in JOD. This adds an optional `dataset:` argument to
   `Provider::Frankfurter`; existing callers are unchanged.
2. Sure's configured exchange-rate provider when PMA does not quote a pair
   (Frankfurter's blended central-bank rate in a default setup).

Wise was considered as an example: its API needs credentials and entitlement
that this setup does not have, so it is not used and not claimed.

**Which quote is used** (`ZakatAssessment::Rates`):

| Quote | Used? | Result |
|---|---|---|
| Published on the report date | yes | definitive |
| Report date is today; latest published quote ≤ 5 days old | yes | definitive (the publisher lags a day or two) |
| Past date with no quote of its own; latest earlier quote ≤ 5 days old (a weekend, a holiday) | yes | **estimate**, with the quote's date shown |
| A rate the user entered with a source, dated within 5 days before the date | yes | **estimate** |
| Older than 5 days | no | review: "rate too old" |
| Dated after the report date, zero, negative, non-finite | no | never stored as usable |
| No source quotes the pair | no | review, with **Enter a rate** next to it |
| Not fetched yet | no | "Getting exchange rates", page refreshes when they arrive |

The 5-day window is the one Sure's own conversions use for a recent rate
(`ExchangeRate.find_or_fetch_rate`).

If the first source's answer is too old for the date (a publisher pausing
over a holiday), the next source is asked, and a recent quote from a later
source is preferred over a stale one from an earlier source.

**Fetching.** The report never calls a provider while rendering. It reads
the `zakat_rate_quotes` cache; anything missing enqueues `ZakatRatesJob`,
which asks each unique pair and date once (at most 12 per run, 5-second
timeout, one retry), stores every answer with its provider, quote date and
retrieval time, and refreshes the user's open pages through Sure's family
stream. Failures are cached briefly (5 minutes) and an unsupported pair for a
day. A quote dated before the requested day is re-checked at most hourly
until a later publication can no longer appear. Only currency codes and
dates leave the app.

**Provider status, checked live on 4 Dec 2026** (development stack): PMA
answered USD→JOD 0.709, ILS→JOD 0.21775 and XAU→JOD 2,562.06 per troy ounce,
all published 2 Dec 2026 (the latest on that date), and full daily series
from Nov 2025 (259 publications, none on Fridays and Saturdays). For a past
date, 30 Nov 2026, it answered 0.709, 0.21477 and 2,591.47, published that
day. Automated tests never call the network: they store deterministic quotes
in the cache, and provider behaviour (success, future date, zero, 422
unsupported, 404, network error) is tested with a stubbed provider.

---

## 5. Nisab (R01)

`ZakatAssessment::Nisab` resolves the threshold for the report date:

1. **Published.** An entry in `Nisab::PUBLICATIONS` whose own context covers
   the date (today only the S03 entry, 23 Feb – 19 Mar 2026): its JOD amount,
   authority and link. The result can be **Zakat due**.
2. **Estimated from gold.** `85 g × (PMA's XAU→JOD price ÷ 31.1034768 g per
   troy ounce)`, at the dated quote rules of §4. Shown as **Estimated from
   85 g of 24k gold**, with the quote date and publisher under Calculation
   details. XAU is fine gold and is taken as 24-karat. The result stays
   **Estimated Zakat** even when everything else is confirmed.
3. **The user's own** dated JOD amount or dated price per gram of 24k gold,
   with a source, used only when no publication covers the date, and only for
   a report date on or up to 5 days after its own date. Always an estimate.

If none is usable the report says **Nisab needs a dated price** and offers
the sourced form; the partial figures stay visible. A synthetic, stubbed or
legacy figure is never shown as published.

---

## 6. Hijri calendar and the Hawl (R02, R15)

**Convention.** Hijri dates use the **tabular Islamic calendar, civil epoch**
(the `islamic-civil` calendar of ICU/CLDR): years of 354 or 355 days, leap
years 2, 5, 7, 10, 13, 16, 18, 21, 24, 26 and 29 of each 30-year cycle. The
server converts both ways (`ZakatAssessment::Hijri`); the Ruby
implementation was checked against the browser's ICU `islamic-civil` for
every day from 1990 to 2060 (25,568 days, identical). Rails stores one
canonical `Date`; Hijri dates are only derived from it or typed and
converted into it.

**Local sighting.** Palestinian months follow moon sighting, which can differ
from the tabular calendar by a day or two. A report carries a correction of
−2…+2 days that shifts every Hijri date it shows and how a Hijri date the
user types is read. The completion date itself can also be corrected; the
report then shows the calculated date beside it.

**Anniversary.** The Hawl completes on the **same Hijri month and day one
Hijri year later**; if that day does not exist (the 30th of a month that has
29 days that year) it is that month's last day. Never 365 or a fixed 354
days.

**Display.** Gregorian first, Hijri in parentheses, on the report date, the
Hawl marks and the date confirmations, in English and Arabic (Arabic uses
Levantine month names and Arabic-Indic digits). Dates are accepted from 1900
to 2100 (1317–1528 AH), so a mistyped year is refused instead of breaking
the page.

**Start.** A start the user set (or one from an earlier setup) is used as is.
Without one, Sure suggests the **earliest day its records show the user's
eligible cash at or above that day's Nisab**, after the last day the records
show it all gone, using the same shares, rates and that day's Nisab (the
published figure in its window, else that day's gold price). If that is the
first day Sure has records for, it says **Earliest date in Sure's records —
your Hawl may have started earlier**. An opening balance or a first import
is only evidence of coverage, never a start by itself. The suggestion needs
the day-by-day price series, which the job fetches once per window (recorded
in the database so the web and worker processes agree; a window ending in the
last few days is fetched again after 12 hours). Series rows are stored under
their own `<source>:series` key, apart from single-date answers, so a series
that repeats a rate over days without a publication can never turn an
estimated weekend quote into an exact one. The suggestion is applied only
when the user chooses **Use this date**.

**Continuity.** A dip below Nisab with some cash remaining keeps the due date
(R15). On the due date (or later):

- if Sure's records cover every day of the year with some of the user's cash
  in them, the year is continuous (cash outside Sure can only add to that);
- if the records show the user's share at zero on some day, Sure asks whether
  all their cash really ran out (a zero in Sure, a transfer gap, missing
  history or zero after debt does not prove it). The user's "No" covers the
  year as it stood when they answered; a zero recorded after that asks again;
- otherwise the user's own answer stands. "Not sure" keeps the dates on
  screen, asks only that question, and keeps the figure an estimate.

A start that is not confirmed against Sure's records (no recorded balances,
or balances that changed since) is asked again **before** the report says
anything about the year, so "Hawl in progress" is only shown for a confirmed
start.

Confirmed total depletion starts a new Hawl from the date Nisab was reached
again (S20), with its own anniversary. When the start is saved, Sure records
the balances it rests on; a later correction that changes them asks for the
start again, and nothing else.

**Dates.** Before the due date the result is **Hawl in progress**. On it,
the amount can be due. After it, the figure is an estimate for the later
date and the report offers **View that date**. Sure never infers when Zakat
was paid.

---

## 7. Debts due on the date (R03)

`ZakatAssessment::DebtReader` reads only liability accounts the user owns in
Sure (a share grant never brings another member's debt in).

| Liability | What Sure suggests |
|---|---|
| Credit card with statement and due days | Sure's own statement summary **as of the report date**: the closed bill less payments made after it, up to the date. Due on or before the date and not fully paid → that remaining amount, with the bill's due date. Paid, nothing owed, or not due yet → nothing (listed quietly). If the newer bill is not due yet, an older bill carried inside it that was still unpaid when it fell due is suggested on its own. |
| Card without a statement cycle, or one Sure cannot read for the date | Review: "Enter any amount that was due and unpaid" |
| Loan, line of credit, other liability with a balance | Review: Sure records what is owed, not what had fallen due. The user enters the installment due and unpaid on the date, or confirms nothing was. A loan's whole balance is never deducted. |

The user can **leave out** or **correct** a suggestion for that bill (a
correction counts as their figure, labelled "Corrected by you"), and **add
other debt due** for creditors Sure does not track, in any currency, due on
or before the date, at their share. A payment already made before the date
is already in the cash and in the card's remaining amount, so it is not
deducted twice; the form asks not to re-enter a debt listed from Sure.

**"Are these all your debts due on this date?"** must be confirmed for the
report date; empty debt data never means "no debt". The confirmation records
a fingerprint of the debts it covered: a new, removed or changed line asks
for it again, and nothing else. The button sends the fingerprint of what the
page showed, so a debt that appears between showing and clicking (a sync,
another tab) is never confirmed unseen; the same holds for the coverage
confirmation and the included accounts.

For an older bill inside a newer one, payments are counted from the day
after the earlier close up to the report date, including a payment made on
the newer statement's close day.

---

## 8. Reading balances you can trust (§15)

`ZakatAssessment::CashReader` reads Sure's own materialized
`Balance#end_cash_balance` rows, in each account's currency. It never
recomputes a balance or converts one. For each included account, on the date:

1. **Eligibility now.** Otherwise a generic "an account can no longer be
   used", with nothing about it shown.
2. **A trusted basis**: the latest opening anchor or reconciliation on or
   before the date, which the stored balance on its own day equals. Rows Sure
   generates before the first anchor never count; the fix links to Sure's own
   **Add a balance** flow for that account.
3. **No foreign-currency entries** from the basis on: Sure cannot show which
   dated rate such an entry was booked at, so the account needs review
   (converting a verified balance is separate from building it).
4. **A stored row** on or before the date, carried forward only if nothing
   happened after it.
5. **A non-negative balance.**
6. **No transfer gap** between two included accounts on the date. A transfer
   between them never creates cash or resets the Hawl.

Everything for one report is read in one `REPEATABLE READ` snapshot.

**Proving the balances are current** (unchanged from V1,
`Account::BalanceRevisions`): every balance-affecting write bumps
`accounts.balance_inputs_revision` in its own transaction (entry callbacks
and the CSV bulk insert); `Balance::Materializer` stores the revision it
covered under the account lock; `Account::Syncer` queues one more sync after
a completed run that missed a write. The report is ready only when every
included account **and every liability the debts are read from** is covered.
Otherwise it shows **Updating balances** while a sync is running, or
**Review needed** with Sure's own **Sync** action when it failed or nothing
is coming. Multi-currency conversion never makes a stale balance look ready.

---

## 9. The calculation and result states (§11–§12)

```
cash  = Σ over included accounts: (balance × share − restricted − interest) × rate to JOD
debt  = Σ over debts that count: amount × share × rate to JOD
base  = max(cash − debt, 0)
Zakat = 2.5% × base, rounded once, half up, to 3 decimals (JOD)
```

The comparison with Nisab uses the unrounded base: **Above Nisab** when
greater, **At Nisab** when equal (equality meets it), **Below Nisab**, or
**Comparison unavailable**. Against an estimated threshold it says so.

| State | When (first match wins) |
|---|---|
| **Updating balances** | a sync or a rate/gold fetch is under way |
| **Review needed** | anything missing, unknown or behind; the reasons are listed with their fixes, and the verified part is shown as "Verified so far" |
| **Below Nisab** | base below the Nisab (qualified if the Nisab is estimated) |
| **Hawl in progress** | the report date is before the Hawl completes |
| **Estimated Zakat** | the Nisab is estimated, a rate is from an earlier day or entered by the user, or the Hawl is unknown, unconfirmed or already past |
| **Zakat due** | otherwise: published Nisab, Hawl completes on the date, every input confirmed |

Arithmetic fixture (tests only, with a test-only published 7,000 JOD):
`6,000 JOD + 40% × 4,000 USD × 0.709 = 7,134.400 JOD`; minus a 100.000 JOD
debt due = **7,034.400 JOD**, **Above Nisab**, **175.860 JOD**. Variants:
cash of 7,100 − 100 = 7,000 is **At Nisab** (175.000 JOD); "Not sure" on the
USD account is **Review needed** with 6,000.000 JOD verified so far.

---

## 10. Privacy, permissions and migration

- `/reports/zakat` always means `Current.user.zakat_assessment`. Every
  account, debt and rate id in the sub-routes is checked against what the
  signed-in user may read on each request; anything else is a 404, with no
  data and no write. Previews render only the user's own figures.
- Eligibility: the user's finance accounts, included in reports, historical,
  manual, **owned by the user**, checking or savings, any currency. A share,
  even `full_control`, is not ownership.
- Rate queries carry only currency codes and dates.
- Choices, debts and reports are deleted with the user (cascades); amounts
  use Sure's `privacy-sensitive` class.

**Migration `20261205090000`** adds `zakat_account_choices`,
`zakat_debt_items`, `zakat_rate_quotes` and the new report columns, and marks
existing reports `inputs_version = 1`. On their next read,
`ZakatAssessment::LegacyUpgrade`:

- keeps the selected accounts included and the other eligible ones left out;
- carries answers over **only if they had been confirmed for the saved date
  and accounts**: "confirmed" ownership becomes All mine on each account,
  restricted-funds and interest answers apply per account, "complete"
  coverage becomes a coverage confirmation;
- turns a threshold **in JOD** into the user's dated threshold with its
  source (it then applies only near its own date); a threshold in another
  currency is **never** read as JOD and stays in the legacy columns, and the
  report points to setting a JOD threshold;
- turns a confirmed debt into a debt **in its original currency**, due on the
  saved date; the debts confirmation carries over only if Sure has no
  liability of its own to suggest for that date;
- keeps the Hawl start and due date as entered (both shown as "From your
  earlier setup", the due date beside the calculated one). The start counts
  as confirmed only if V1 had it confirmed for the saved date and accounts
  and the recorded balance on that day is unchanged; otherwise it is asked
  again and V1's depletion answer is not carried over;
- leaves the legacy columns untouched and sets the method to `PS-CASH-V2`.

---

## 11. Architecture

| Piece | Files |
|---|---|
| Report, choices, debts, quotes | `app/models/zakat_assessment.rb`, `zakat_account_choice.rb`, `zakat_debt_item.rb`, `zakat_rate_quote.rb`; migrations `20261204120000`, `20261205090000` |
| Calculation | `app/models/zakat_assessment/policy.rb` (pure), `evaluation.rb` (one snapshot, one path) |
| Readers | `cash_reader.rb`, `debt_reader.rb`, `rates.rb`, `rate_source.rb`, `nisab.rb`, `hijri.rb`, `date_input.rb`, `legacy_upgrade.rb` |
| Rates job | `app/jobs/zakat_rates_job.rb`; `app/models/provider/frankfurter.rb` (`dataset:`) |
| Freshness | `app/models/account/balance_revisions.rb`, `entry.rb`, `balance/materializer.rb`, `account/syncer.rb`, `transaction_import.rb` |
| UI | `app/controllers/zakat_reports_controller.rb`, `app/controllers/zakat_reports/*` (accounts, debts, debt decisions, threshold, rates, Hawl, date, date preview), `app/views/zakat_reports/**`, `app/helpers/zakat_reports_helper.rb`, `app/javascript/controllers/zakat_{form,date,preview}_controller.js` |
| Copy | `config/locales/views/zakat_reports/{en,ar}.yml`, `config/locales/models/zakat_assessment/{en,ar}.yml` |
| Demo data | `app/models/demo/zakat_generator.rb`, `lib/tasks/zakat_demo.rake` |

The screens use Sure's Reports shell and design system (`DS::Card`,
`DS::Dialog` drawers, `DS::Disclosure`, `DS::Link`, `DS::Button`,
`DS::Alert`), tokens, icons, dark mode, Turbo and Stimulus. English amounts
always carry ISO codes with the currency's own decimals (`8,000.000 JOD`,
`100.00 USD`), never a symbol; Arabic keeps each amount and code in one
left-to-right unit inside right-to-left text.

---

## 12. Assumptions and known limits

- The user's answers about ownership, coverage, debts and the Hawl are taken
  as given for what they cover.
- **Hawl suggestion before debts**: the suggested start compares cash with
  that day's Nisab without deducting debts that were due on that day. It is
  labelled so and applied only when the user chooses it.
- **Earlier unpaid card bills** are split out only one cycle back; older
  ones need the review path.
- **Loans**: Sure does not reconcile schedule rows against payments, so a
  loan is always a review item, never an automatic deduction.
- **Foreign-currency entries inside an account** stop that account (Sure
  cannot show their booking rate).
- **Linked or provider accounts**, gold, property, investments, trade stock,
  crypto, receivables and unpaid salaries are not read; owned non-cash
  accounts are listed as "not covered by this method".
- **Arabic** is shown with `?locale=ar` or an Arabic `Accept-Language`. Sure's
  language picker does not list Arabic and its layout has no RTL support, so
  only these pages turn right to left; the rest of the app falls back to
  English.
- **Rates**: PMA publishes on working days, usually a day or two behind; a
  past weekend date is therefore an estimate. One provider dataset is used for
  the day-by-day series.
- **Ownership metadata**: Sure records an owner and share grants, not a
  percentage or its dates, so the share always comes from the user in the
  Account details drawer. No "Set Zakat details" link was added to Sure's
  own account forms.
- **Wise** is not used: its rates API needs credentials and entitlement this
  setup does not have.
- This is a calculation aid, not a fatwa.

---

## 13. Tests and checks actually run

See the table at the end of [`demo-runbook.md`](demo-runbook.md#checks-run-on-this-branch)
for the exact results on this branch and the commands to rerun them.
