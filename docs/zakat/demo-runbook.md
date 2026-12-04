# Zakat live demo runbook

Everything here is synthetic: the family, people, accounts and amounts are
made up for the demo. Do not use a real person's data.

## Before the demo

```sh
# inside the devcontainer (docker compose project sure_devcontainer), with bin/dev running
bin/rails db:migrate
bin/rails demo_data:zakat          # idempotent; WITH_REPORT=1 also answers every question
```

Sign in at <http://localhost:3000> as **`zakat@example.com` / `Password1!`**
(synthetic credentials from `Demo::ZakatGenerator`), then open
**Reports → Zakat** (`/reports/zakat`). To start the walkthrough from the
first report again:

```sh
bin/rails runner 'User.find_by!(email: "zakat@example.com").zakat_assessment&.destroy!'
```

What the generator creates (family "Zakat demo family", timezone Asia/Hebron):

| Account | Owner | Currency | History |
|---|---|---|---|
| Current account (checking) | Demo User | JOD | 3,000 on 20 Nov 2025; +6,000 "Year-end bonus" 10 Dec 2025; −3,000 "Car repair" 10 May 2026 → 6,000 |
| Family savings (savings) | Demo User | USD | 4,000 since 20 Nov 2025 |
| Shekel wallet (checking) | Demo User | ILS | 1,000 since 20 Nov 2025 |
| Visa card (credit card, statement day 5, due day 25) | Demo User | JOD | 100 "Pharmacy" 20 Oct 2026 → billed 5 Nov, due 25 Nov, unpaid |
| Partner savings (savings) | Demo Partner, **shared with Demo User, full control** | JOD | 5,000 — must never appear in Demo User's report |

The page fetches rates in the background on first open (a few seconds, then
it refreshes by itself). Open it once before presenting.

## Five minutes

| Time | Do | Show / say |
|---|---|---|
| 0:00 | Reports → **Zakat** | Today's date in both calendars. **Review needed**: three accounts preselected, nothing declared. Partner savings is not listed: sharing is not ownership. The card bill is already suggested: *Visa card, from Sure, due 25 November 2026, −100.000 JOD*. |
| 0:40 | Click **Family savings** → **Partly mine**, type `40` | The drawer previews from the server: *Your share: 1,600.00 USD · 1,134.400 JOD*. Answer **No** for restricted funds and interest. **Save**. |
| 1:20 | Answer **Current account** and **Shekel wallet**: All mine, No, No | Each row shows its own currency, its balance date and its JOD contribution (6,000.000 JOD; 1,134.400 JOD; 217.750 JOD at PMA's 0.21775). |
| 1:50 | **Yes, it's all here**, then **Yes, that's all** | Confirmations are for this date only. Result: **Estimated Zakat 181.304 JOD** (on 4 Dec 2026: 7,352.150 − 100.000 = 7,252.150 JOD × 2.5%). Nisab card: **Estimated from 85 g of 24k gold · 2 December 2026**, **7,001.632 JOD**, ✓ **Above Nisab**, "compared with an estimated threshold". |
| 2:40 | Hawl card | "Earliest qualifying date in Sure: **10 December 2025 (19 Jumada al-Akhirah 1447 AH)**" — the day the bonus lifted the cash over that day's gold Nisab. **Use this date**. The timeline marks Start, Assessment and **Completes 30 November 2026 (19 Jumada al-Akhirah 1448 AH)**: one Hijri year, not 365 days. The May dip below Nisab did not reset it: the records show cash every day. |
| 3:20 | **View that date** (in the result) | The report moves to 30 Nov 2026. Only coverage and debts are asked again (they were confirmed for another date). Confirm both. **Estimated Zakat 181.229 JOD**: rates and gold now from 30 Nov (ILS 0.21477, gold 2,591.47 JOD/oz → Nisab 7,082.004 JOD). The only remaining reason it is an estimate: the Nisab comes from gold, not a publication. |
| 4:00 | Open **Calculation details** | "1 USD = 0.709 JOD · Published 30 November 2026 · Palestine Monetary Authority (via Frankfurter)", the gold formula, the Hijri convention, the method version and the sources. The 7,000 JOD announcement applies to its own season (23 Feb – 19 Mar 2026) only. |
| 4:20 | Optional: `?locale=ar` | Right to left, Levantine months, Arabic-Indic digits in dates, ISO amounts kept intact. |
| 4:40 | Optional backdated change | Imports → paste [`demo/zakat-demo-withdrawal.csv`](demo/zakat-demo-withdrawal.csv) into **Current account** (date, amount, name; "Incomes are negative") → Publish. While the worker rebuilds: **Updating balances**. Then: 5,349.170 − 100 = 5,249.170 JOD, **Below Nisab**. Delete the transaction to return. |

## Values to expect

| Report date | Cash share | Debt due | Eligible cash | Nisab (gold) | Result |
|---|---|---|---|---|---|
| 4 Dec 2026 (quotes of 2 Dec) | 7,352.150 JOD | 100.000 JOD | 7,252.150 JOD | 7,001.632 JOD | Estimated Zakat 181.304 JOD; Hawl past due → "View that date" |
| 30 Nov 2026 (quotes of 30 Nov) | 7,349.170 JOD | 100.000 JOD | 7,249.170 JOD | 7,082.004 JOD | Estimated Zakat 181.229 JOD; Hawl completes on the date |
| 30 Nov 2026 after the CSV withdrawal | 5,349.170 JOD | 100.000 JOD | 5,249.170 JOD | 7,082.004 JOD | Below Nisab |

Figures depend on the published quotes for the date; a later report date
uses later quotes.

## If something goes wrong

- **"Getting exchange rates" stays**: check the worker in the `bin/dev`
  terminal and that the container can reach `api.frankfurter.dev`. Without
  network, enter a rate under Calculation details (it marks the result an
  estimate) or set a threshold with its source.
- **"Updating balances" stays**: the account sync is queued or failed; use
  the **Sync** button the report shows.
- **Wrong family**: sign out and sign in as `zakat@example.com`.

## Checks run on this branch

Results recorded on 4–5 December 2026 in the devcontainer (Rails 8.1,
PostgreSQL 18, Redis, Sidekiq, Selenium):

| Check | Result |
|---|---|
| Zakat model, controller and request tests (`test/models/zakat_assessment*`, `test/controllers/zakat_reports_controller_test.rb`) | 122 runs, 6,455 assertions, 0 failures, 0 errors |
| System tests: the Zakat journey (account drawer, 40% share, confirmations, estimate, 375 px width with no sideways scroll) and the three existing Reports system tests | 20 runs, 87 assertions, 0 failures |
| Full Rails suite, `PARALLEL_WORKERS=3 bin/rails test` | 20,397 runs, 128,812 assertions, 0 failures, 0 errors, 9 skips |
| RuboCop (changed Ruby files) · erb_lint (Zakat views) · Biome (Zakat Stimulus controllers) | no offenses |
| `bin/brakeman --no-pager` | 0 warnings |
| Migration `20261205090000` rolled back and re-applied (`db:migrate:redo`) | clean; schema identical apart from PostgreSQL 18 dump order |
| Independent review of the whole diff (authorization, FX dates, debts, Hawl, migration, UI) | 15 findings, all fixed with regression tests; no cross-user or cross-family access found |
| Live, on the development stack with the real worker | first report preselected; 40% share preview 1,600.00 USD · 1,134.400 JOD; 4 Dec: Estimated Zakat 181.304 JOD; Hawl suggestion 10 Dec 2025, due 30 Nov 2026; 30 Nov: 181.229 JOD; a backdated 2,000 JOD withdrawal showed Updating balances, then Below Nisab, and deleting it restored the estimate; English and Arabic pages and all drawers render without missing translations or currency symbols |

The CSV import itself was exercised live in the first version of this
report; the balance-revision path it relies on is unchanged.

```sh
bin/rails test test/models/zakat_assessment test/models/zakat_assessment_test.rb test/controllers/zakat_reports_controller_test.rb
bin/rails test test/system/zakat_report_test.rb
PARALLEL_WORKERS=3 bin/rails test      # full suite; more workers exhausted the 7.6 GiB Docker VM here
bin/rubocop && bundle exec erb_lint ./app/views/zakat_reports && npx biome check app/javascript/controllers && bin/brakeman --no-pager
```
