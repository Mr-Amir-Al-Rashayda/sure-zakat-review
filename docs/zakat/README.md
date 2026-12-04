# Zakat on recorded cash (`PS-CASH-V1`)

A personal report in **Reports → Zakat** that estimates Zakat on the cash a
user records in Sure, explains every figure, and recalculates after the
ledger changes, including backdated edits and CSV imports.

> **What the product claims.** "An estimate of Zakat based on the Palestinian
> official and independent sources cited for each rule, within the cases and
> assumptions shown." It is not a fatwa, not an official calculation, not
> approved by the Ministry of Awqaf, and not a clone of any Ministry
> calculator. Sure does not hold a current universal Nisab.

| | |
|---|---|
| Method | `PS-CASH-V1` (shown with every result and stored with the inputs) |
| Research reference | [`PS_Sure_Zakat_Research_AR_v0.4.md`](PS_Sure_Zakat_Research_AR_v0.4.md), revision `PS-ZAKAT-SOURCES-0.4` (Arabic, 23 sections, unchanged) |
| Live-demo runbook | [`demo-runbook.md`](demo-runbook.md) |
| Branch base | `we-promise/sure@fc0565524` |

The research reference is the source of truth for behaviour. Section numbers
below (§) point into it; rule codes (R01…) and source codes (S03…) are its own.

---

## 1. Sources and who said what

The method attributes each rule to the body that published it. Two kinds of
source are used, and they are kept apart:

| Body | Status | Used for |
|---|---|---|
| **Palestinian Dar al-Ifta** and the **Higher Fatwa Council** (Majlis al-Iftaʾ al-Aʿla) | Official Palestinian fatwa authority (S00) | Nisab valued in gold and the 2026 announcement (S03, S05); lunar Hawl, end-of-Hawl wealth and the 2.5% rate (S04, S06); due versus deferred debt (S04) |
| **Islamic Council for Fatwa in the Palestinian interior** (al-Majlis al-Islami lil-Iftaʾ fil-Dakhil al-Filastini), Fatwa Bank item 189 | An **independent** scholarly body (S15), not the Palestinian Dar al-Ifta | The cash Hawl rule: the two ends of the Hawl count, a dip during the year keeps the due date, and total depletion is the exception (R15) |
| Al-Tawalbeh (2021), IUG Journal (S20) | Academic study | A new Hawl starts when Nisab is reached again after total depletion |

The Ministry of Awqaf runs the Zakat fund and services (S01, S02); no
published Ministry algorithm was found, so none is claimed.

### Rules applied by `PS-CASH-V1`

| Rule | What the method does | Sources |
|---|---|---|
| **R01** Nisab | The user enters a positive Nisab for the assessment date, in the accounts' currency, with its source and kind: a *published* figure they confirm applies, or *their estimate* (85 g of 24-karat gold at a dated local price). The 2026 announcement's 7,000 JOD (23 Feb 2026, 85 g × ≈83 JOD/g = 7,055 JOD, announced as 7,000 and subject to change) is shown only as labelled reference text and used only in synthetic tests and demo data. It is never pre-filled. | S03, S05 |
| **R02** Hawl and rate | Lunar year; Zakat is 0.025 × the whole base held at its end. The user supplies the Gregorian date of the lunar anniversary; Sure never derives it from account creation, first import or a fixed day count. | S04, S06 |
| **R03** Debt | Only personal debt **due and unpaid on the assessment date**, confirmed by the user, is deducted, once. Deferred loan principal, future instalments, future expenses and payments already reflected in cash are not deducted. | S04 |
| **R15** Partial dip / depletion | A confirmed dip with some eligible cash remaining keeps the original due date. Confirmed total depletion starts a new cycle from Nisab being reached again, with its own supplied due date. | S15, S20 |

R12 (wealth discovered later keeps its years) shapes a design choice:
ownership dates come from the user's dated inputs and Sure's balance
history, never from `created_at`. The other rules in the research reference
(R04–R11, R13, R14) cover wealth types and payment questions outside P0; see §9.

**A documented difference of opinion (§8.1, §21.1).** The independent
council (S15/S16) describes deducting one year of instalments in some
long-instalment cases. `PS-CASH-V1` uses the narrower Dar al-Ifta
distinction: debt due on the date only. The report says so, and does not
switch between opinions to reach a lower or higher figure.

---

## 2. Scope (P0)

Supported:

- One or more **manual** `Depository` accounts of subtype **checking** or
  **savings**, all in **one native currency** (the family's display currency
  is irrelevant).
- Accounts the user **owns** in Sure, that are in the user's finance
  accounts and **included in reports**. Closed (`disabled`) accounts are
  included for past dates.
- Any assessment date today or earlier, so past dates work.
- Results that follow adds, edits, date moves, deletes (including the last
  entry), backdated reconciliations, transfers and CSV imports, once Sure's
  worker has rebuilt the balances.

Not supported (roadmap in §9): FX conversion, linked or provider accounts,
partial or joint ownership, gold, silver, investments, property, crypto,
business stock, payments and arrears, and monthly charts.

---

## 3. What the user provides

The user sets up the report by choice from Reports (nothing is created on the
first visit). One form, in five groups:

1. **Date and accounts.** Assessment date and the eligible accounts. Other
   owned wealth the method cannot read (CDs, HSAs, investments, property and
   so on) is listed as a coverage hint.
2. **Confirmations for that date.** Each has an explicit "I don't know":
   - ownership and access: confirmed / unknown;
   - coverage of all relevant wealth: complete / incomplete / unknown;
   - restricted money: none / present / unknown;
   - unseparated bank interest: none / present / unknown.
3. **Nisab.** Kind (published / estimate), amount, source title, optional
   http(s) link and publication or pricing date, and an explicit
   "applies to this date and currency" confirmation.
4. **Debt due on the date.** None / a confirmed amount / unknown or complex.
5. **Hawl.** The date Nisab was first reached, the Gregorian date the lunar
   year completes, whether Nisab was met at the start (confirmed / unknown),
   and whether the eligible cash ever ran out completely (no / yes / unknown).
   If it ran out, the restart date and the new due date are asked for.

The form never asks for religion, and nothing is switched on by locale,
country or family activity.

**Scoped confirmations (§6.2, §10).** Confirmations are stored with the scope
they were given for: `{as_of, account_ids, currency}`. When the date, the
accounts or the currency changes, the next save keeps the new scope, but the
report shows *incomplete: confirm again* until the user confirms the
statements for the new scope. A historical correction is handled differently:

- If it changes the pooled balance **on the Hawl start date** (the premise of
  "Nisab was met at the start"), the Hawl becomes *needs confirmation again*.
- If the record now shows the pool **at zero** during the cycle while the
  user said "some always remained", the Hawl also needs confirmation again.
  The data conflicts with the confirmation, and Sure does not assume either way.
- A change that only moves later or ending cash updates the amount, and the
  confirmations stay valid. No re-save is needed.

---

## 4. The calculation

With verified cash `C`, confirmed due debt `D` and Nisab `N`, all in the
same currency:

```
base  = max(C − D, 0)
meets = base ≥ N          # exact decimals, before any rounding; equality meets
zakat = round(0.025 × base, currency minor unit)   # only after multiplying
```

JOD has three decimals (Sure's `config/currencies.yml`), so JOD results
show three. Worked examples, each a passing test (N = 7,000 JOD synthetic):

| Case | Cash | Debt | Base | Result |
|---|---:|---:|---:|---|
| T01 | 6,999.000 | – | 6,999.000 | below Nisab, **0.000** |
| T45 | 6,999.999 | – | 6,999.999 | below Nisab (compared before rounding) |
| T02 | 7,000.000 | – | 7,000.000 | **175.000** (equality meets Nisab) |
| T03 | 10,000.000 | – | 10,000.000 | **250.000** |
| T04 | 4,000 + 4,000 | – | 8,000.000 | **200.000** |
| T08 | 10,000.000 | 3,000 | 7,000.000 | **175.000** |
| T09 | 10,000.000 | 4,000 | 6,000.000 | below Nisab, 0.000 |
| T45 | 7,123.457 | – | 7,123.457 | **178.086** (178.086425 rounded) |

Per-account rows show each account's contribution and the date of the
balance used. Nisab, debt and Hawl apply to the combined total; no account
gets a Zakat amount of its own.

---

## 5. Result contract and states (§11–§12)

`ZakatAssessment::Policy#result` returns:

| Field | Meaning |
|---|---|
| `methodology_version` | `PS-CASH-V1` |
| `as_of`, `currency` | Assessment date and native currency |
| `data_status` | `ready`, `updating`, `stale`, `failed` or `incomplete` |
| `verdict` | `due_under_policy`, `below_nisab`, `hawl_not_elapsed`, `conditional_estimate` or `unavailable` |
| `cash_total`, `eligible_due_debt`, `zakatable_base` | The trustworthy components only; `nil` when not determined |
| `nisab_amount`, `nisab_kind`, `meets_nisab` | The threshold used and the exact comparison |
| `hawl_status`, `hawl_due_date` | `confirmed`, `not_elapsed`, `past_due`, `unknown` or `needs_reconfirmation` |
| `rate` | `0.025` |
| `due_amount` | `0` for below Nisab; the amount for due under policy; otherwise `nil` |
| `estimated_amount` | Only for a conditional estimate whose base meets the threshold used |
| `reasons`, `conditions` | Why a result is blocked, and why an estimate is conditional |
| `rule_refs` | `R01 R02 R03 R15` |

The first matching row wins:

| # | Condition | `verdict` | `data_status` | Amount shown |
|---|---|---|---|---|
| 1 | A needed rebuild is queued or running, freshness is unproven, or the relevant sync failed | `unavailable` | `updating` / `stale` / `failed` | none, and no previous figure presented as current |
| 2 | Coverage, ownership, restricted funds, interest, selection, history basis, currency, transfer gap, debt or Nisab incomplete | `unavailable` | `incomplete` | none; verified cash shown as the trustworthy part |
| 3 | Ready and base below a **published** Nisab | `below_nisab` | `ready` | `due_amount = 0`, regardless of Hawl |
| 4 | Ready, published Nisab met, Hawl due date still ahead | `hawl_not_elapsed` | `ready` | none; the due date is shown |
| 5 | Ready, and the Nisab is an estimate, the Hawl is unknown or needs confirmation, or the date is after the due date | `conditional_estimate` | `ready` | `estimated_amount` only if the base meets the threshold used; below an estimated threshold there is no prominent zero |
| 6 | Ready, published Nisab met, confirmed Hawl completes on the assessment date | `due_under_policy` | `ready` | `due_amount` |

A verified zero (row 3, or a recorded zero balance) is different from a
missing record, which blocks the result (row 2). An assessment after the due
date is an estimate that points the user back to the due date.

---

## 6. Reading balances you can trust (§15)

`ZakatAssessment::CashReader` sums Sure's own materialized
`Balance#end_cash_balance` rows. It never recomputes a balance and keeps no
ledger. For each selected account, on the assessment date, it requires:

1. **Eligibility now.** The id is still in the user's eligible scope (§7).
   Otherwise the report lists a generic "review your selection", with no
   name, balance or reason for that account.
2. **A trusted basis.** The latest `opening_anchor` or `reconciliation`
   valuation on or before the date, in the account currency. The stored
   balance on the basis day must equal the basis amount, proving the history
   starts from it. Rows Sure generated before the first anchor from a zero
   seed never count (T51).
3. **No foreign-currency activity** from the basis day to the date, in the
   entries Sure's balance calculation uses (settled, no split parents).
   Sure can silently drop an unconvertible entry while the balance row keeps
   the account currency, so a balance row "in JOD" proves nothing on its own
   (T52). Future and pending entries are ignored.
4. **A stored row** on or after the basis and on or before the date. It is
   carried forward, with its own date shown, only if no activity falls after it.
5. **A non-negative balance.** A negative one needs review and is never offset.
6. **No transfer gap.** On a day between the two legs of a confirmed
   transfer between selected accounts, the day is incomplete and no
   depletion is inferred (T32). With both legs reflected, the pooled total is
   conserved because balances are summed once (T31).

All reads for one report happen in a single `REPEATABLE READ` snapshot, so a
sync finishing mid-read cannot mix old and new figures.

### Proving the balances are current

A status flag, a timestamp on a surviving row, a fixed wait or an enqueued
job cannot prove the stored balances include the latest write. A deleted
entry leaves no row to timestamp. The branch adds a small revision guarantee
to Sure's existing path (`Account::BalanceRevisions`):

- Every balance-affecting write bumps `accounts.balance_inputs_revision` **in
  the write's own transaction**. That means entry create and destroy, and
  changes to amount, currency, date, account or split parent (`Entry`
  callbacks). It includes the CSV bulk insert, which skips callbacks
  (`TransactionImport#import!`).
- `Balance::Materializer` reads that counter **after locking the account
  row** and stores it as `balances_materialized_revision` in the transaction
  that persists the balances. A write after the lock waits for the
  materialization to commit, so it is never counted as covered.
- **Gap found and fixed.** `Syncable#sync_later` folds a write into an
  already running sync, and `expand_window_if_needed` cannot widen a sync
  that has started, so that write could be missed. `Account::Syncer` now
  queues one more sync after a *completed* run whose materialization did not
  cover the latest write (T46). It never does this after a failed run, which
  would loop.

The report is `ready` only when every selected account's counters match.
Otherwise it is `updating` while an account or family sync is under way
(this covers the CSV window: publish commits, then the family sync schedules
the account syncs); `failed` if the last sync failed; and `stale` if nothing
is coming. Recovery uses Sure's own per-account **Sync** action, shown only
for the user's own selected accounts. When a sync completes, Sure's existing
family-stream sync toast morph-refreshes the open report; no new channel or
worker was added.

---

## 7. Privacy and permissions (§16)

- The URL carries no id: `/reports/zakat` always means
  `Current.user.zakat_assessment`. Each member of a family has their own
  inputs and report (T57).
- The eligible scope starts from `Current.user.finance_accounts`, then keeps
  only accounts that are included in reports, historical, manual,
  **owned by the user** (`owner_id`), and checking or savings. A share grant,
  even `full_control`, is not ownership (T41, T06).
- The scope is applied when the form is built, on save (forged, other-family
  or revoked ids fail with one generic message, T42), and again on every
  read (T43).
- Balances, transfers, sync states and recovery actions are only read for
  accounts that pass the scope. Nothing about an unauthorized counterparty
  is shown.
- Inputs are deleted with the user (`dependent: :destroy` and
  `ON DELETE CASCADE`), unique per user at the database level.
- Amounts use Sure's `privacy-sensitive` class, so privacy mode blurs them.

---

## 8. Architecture

| Piece | File | Responsibility |
|---|---|---|
| Inputs | `app/models/zakat_assessment.rb`, migration `20261204120000` | One row per user; decimals, dates, enums with "unanswered" as `nil`; scope validation; scoped confirmations |
| Policy | `app/models/zakat_assessment/policy.rb` | Pure: verified figures in, result contract out (§11–§13). No database access. |
| Balance reader | `app/models/zakat_assessment/cash_reader.rb` | Eligibility, basis, currency, carry-forward, transfer gap, freshness, consistent snapshot |
| Evaluation | `app/models/zakat_assessment/evaluation.rb` | Inputs to blocking reasons; the Hawl state, including R15 and reconfirmation; runs the policy |
| Freshness | `app/models/account/balance_revisions.rb`, `entry.rb`, `balance/materializer.rb`, `account/syncer.rb`, `transaction_import.rb` | The revision guarantee in Sure's existing write and sync path |
| UI | `app/controllers/zakat_reports_controller.rb`, `app/views/zakat_reports/*`, `app/helpers/zakat_reports_helper.rb`, `app/javascript/controllers/zakat_form_controller.js` | Reports entry, intro, form and report, using `DS::Card`, `DS::Alert`, `DS::Pill`, `DS::DetailRow`, `DS::Table`, `DS::Disclosure` and `DS::Link`/`DS::Button` |
| Copy | `config/locales/views/zakat_reports/{en,ar}.yml`, `config/locales/models/zakat_assessment/{en,ar}.yml` | All strings through I18n |
| Demo data | `app/models/demo/zakat_generator.rb`, `lib/tasks/zakat_demo.rake` | Synthetic JOD accounts built through Sure's normal paths |

Nothing calculated is stored. There is no parallel ledger, no Zakat worker
and no "rebuild everything" button.

---

## 9. Assumptions, limits and roadmap

Assumptions (shown in the report's "Method, assumptions and sources"):

- The user's confirmations of ownership, access, coverage, debt and Hawl are
  taken as given for the stated scope.
- The Nisab is the figure the user enters for the date. Sure does not
  fetch gold prices and assumes no expiry for an announcement that states none.
- The Hawl due date is the user's own Gregorian equivalent of the lunar anniversary.
- When the Hawl starts, the user confirms Nisab was met for the same scope of
  wealth and debt (§5.2). P0 does not check the start-date Nisab against the
  ledger, which may differ from the end-date Nisab (S15).

Known limits (out of P0, with the conservative behaviour in place):

| Case | Behaviour now | Roadmap |
|---|---|---|
| Mixed currencies, FX (T13–T15) | Accounts in two currencies cannot be combined; foreign-currency activity makes an account incomplete | P1: dated, traceable rates with a same-day policy |
| Linked or provider accounts | Not eligible; listed as wealth the method cannot read | P1, after testing their sync path |
| Joint or partial ownership (T05) | Not eligible; the user confirms full ownership | P1: a dated share of ownership |
| Gold, silver, property, investments, trade stock, crypto (T16–T23) | Not read; the user marks coverage incomplete | P2, each with its own rules (R04–R09) |
| Unpaid salaries and receivables (R10, R11, T24, T25) | Not modelled | Research §8.3–8.4 |
| Payments, intention, arrears, advance payment (R13, R14, T26, T27) | No settlement; a "charity" category never pays Zakat | Research §9 |
| Monthly estimate (T44) | Not shown | P2: independent month-end points, never summed |
| Instalment-year deduction (S15/S16) | Not applied, and documented | Needs its own inputs and sources |
| Bulk writes that bypass callbacks outside CSV transaction import (provider syncs and other import types) | Do not bump the revision; linked accounts are out of scope anyway | Bump in those writers if they become eligible |
| Two concurrent transfers between the same pair in opposite directions | Each bumps both accounts in id order to limit deadlocks; Postgres would abort one if it still happened | Monitor |

**Arabic and RTL.** Arabic copy ships for this feature. Sure's language
picker does not list Arabic (`LanguagesHelper::SUPPORTED_LOCALES`) and its
layout has no RTL support, so Arabic is not enabled app-wide. With the new
`ar` files, `?locale=ar` (or an Arabic `Accept-Language`) shows this page in
Arabic, and the page sets `dir="rtl" lang="ar"` on its own content. The rest
of the app falls back to English. Enabling Arabic app-wide (the picker,
layout direction, date and number formats) is separate work.

---

## 10. Acceptance scenarios that were run

The matrix of §20.1 maps to Minitest cases. Every listed test passes on this
branch; the commands are in §11.

| Group | Scenarios | Where |
|---|---|---|
| Calculation and Nisab | T01, T02, T03, T04, T45 (twice, incl. JOD rounding), T48; a recorded zero versus a missing row; an estimated Nisab that is met (estimate only) and below (no amount) | `test/models/zakat_assessment/policy_test.rb`, `cash_reader_test.rb` ("a recorded zero is a valid balance", T51), `zakat_assessment_test.rb` (T48) |
| Debt | T07, T08, T09, T10, T11, T12; unknown debt blocks; debt and Nisab in the report currency only | `policy_test.rb`, `zakat_assessment_test.rb` (T12, mixed currencies), `zakat_reports_controller_test.rb` (unknown debt) |
| Hawl | T28, T29 (zero during the cycle; start-balance correction), T30, T49, T50 (known and unknown restart), a date after the due date | `policy_test.rb`, `zakat_assessment_test.rb` |
| Balance reading | T47, T51, T52, T53; last row on or before the date; carry-forward; a future row ignored; negative balance | `cash_reader_test.rb` |
| Changes and sync, run through the real `SyncJob` | T31, T32, T33, T34 (incl. deleting the last entry), T35, T36, T37, T46, T54, T55. T26 is covered indirectly: entries created today with past dates change the past result (T33, T35) | `cash_reader_test.rb` |
| Access and coverage | T06, T41, T42, T43 (revoked, excluded), T56, T57; an incomplete-coverage answer; same-family and cross-family reads and writes | `zakat_assessment_test.rb`, `cash_reader_test.rb`, `zakat_reports_controller_test.rb` |
| Journey | Reports → Zakat → setup → result in a real browser (Selenium) | `test/system/zakat_report_test.rb` |

Also run by hand against the development stack (Rails, PostgreSQL, Redis
and Sidekiq via `bin/dev`): demo setup, the report at 250.000 JOD, a
backdated 2,000 JOD withdrawal through Sure's own transaction form (the
worker rebuilt it in about 2 s and the report showed 200.000 JOD with the
confirmations kept), and the CSV and gap steps in the runbook.

Future-only scenarios (not P0, kept for the roadmap): T05, T13 (FX part),
T14–T25, T27, T38–T40, T44.

---

## 11. Verify it yourself

Results on this branch (devcontainer, 4 December 2026):

| Check | Result |
|---|---|
| Zakat unit, integration and request tests | 78 runs, 410 assertions, 0 failures |
| Full suite, `bin/rails test` (`PARALLEL_WORKERS=3`) | 20,353 runs, 122,697 assertions, 0 failures, 0 errors, 9 skips |
| System tests: `zakat_report_test.rb` and the three existing Reports system tests | 20 runs, 0 failures |
| `bin/rubocop` (changed files) · `erb_lint` (changed views) · Biome (new controller) | no offenses |
| `bin/brakeman --no-pager` | 0 warnings |

With 8 parallel workers, the full suite used about 6.5 GiB of the 7.6 GiB
Docker VM on the development laptop and the dev server was OOM-killed. Use
`PARALLEL_WORKERS=3` there.

```sh
# inside the devcontainer (docker compose project sure_devcontainer)
bin/rails db:migrate
bin/rails test test/models/zakat_assessment test/models/zakat_assessment_test.rb test/controllers/zakat_reports_controller_test.rb
DISABLE_PARALLELIZATION=true bin/rails test test/system/zakat_report_test.rb
bin/rails test                      # full suite
bin/rubocop && bundle exec erb_lint ./app/**/*.erb && npm run lint && bin/brakeman --no-pager
```

See [`demo-runbook.md`](demo-runbook.md) for the synthetic demo data and the five-minute walkthrough.
