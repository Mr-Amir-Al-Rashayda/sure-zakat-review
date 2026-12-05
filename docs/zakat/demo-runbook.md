# Zakat live demo runbook

Everything here is synthetic: the family, people, accounts and amounts are
made up for the demo. Do not use a real person's data.

## Before the demo

```sh
# inside the devcontainer (docker compose project sure_devcontainer), with bin/dev running
bin/rails db:migrate
bin/rails demo_data:zakat          # idempotent; WITH_REPORT=1 also answers every question
bin/rails demo_data:zakat_history  # optional: 2020-to-today household history for Sure's dashboards
```

`demo_data:zakat_history` (idempotent, about 3,000 synthetic entries) adds
the partner's **Household checking**, **Household savings**, **Household
Mastercard**, **Investment portfolio** and a **Car loan** (2022 to 2026), in
USD, shared with Demo User with full control and included in their finances.
Net worth, cash flow, spending, budgets and recurring then have seven years to
show. It also values the home and car from 1 January 2020 (a valuation each
January, reaching 85,000 and 9,000 JOD on 20 November 2025), using Sure's
dinar rates for those years. The user's Zakat report never reads the
household accounts (sharing is not ownership) and counts neither the home nor
the car (personal use), so every Zakat figure below stays as it is. Net worth
still steps up a little on 20 November 2025, when the walkthrough's cash
accounts and land begin.

Sign in at <http://localhost:3000> as **`zakat@example.com` / `Password1!`**
(synthetic credentials from `Demo::ZakatGenerator`), then open
**Reports → Zakat** (`/reports/zakat`). The family is set up like Sure's own
demo (USD, English); the Zakat report always works in JOD. To start the
walkthrough from the first report again:

```sh
bin/rails runner 'User.find_by!(email: "zakat@example.com").zakat_assessment&.destroy!'
```

What the generator creates (family "Zakat demo family", timezone Asia/Hebron):

| Account | Owner | Currency | History |
|---|---|---|---|
| Current account (checking) | Demo User | JOD | 3,000 on 20 Nov 2025; +6,000 "Year-end bonus" 10 Dec 2025; −3,000 "Car repair" 10 May 2026 → 6,000 |
| Family savings (savings) | Demo User | USD | 4,000 since 20 Nov 2025 |
| Shekel wallet (checking) | Demo User | ILS | 1,000 since 20 Nov 2025 |
| Home (property) | Demo User | JOD | 85,000 since 20 Nov 2025 (with the history command: 76,000 on 1 Jan 2020, revalued each January) |
| Land plot for sale (property) | Demo User | JOD | 12,000 on 20 Nov 2025, revalued 14,000 on 1 Oct 2026 |
| Family car (vehicle) | Demo User | JOD | 9,000 since 20 Nov 2025 (with the history command: 13,500 on 1 Jan 2020, lower each January) |
| Visa card (credit card, statement day 5, due day 25) | Demo User | JOD | 100 "Pharmacy" 20 Oct 2026 → billed 5 Nov, due 25 Nov, unpaid |
| Partner savings (savings) | Demo Partner, **shared with Demo User, full control** | JOD | 5,000 — never part of Demo User's report |

The page fetches rates and the day-by-day history in the background on first
open (a few seconds, then it refreshes by itself). Open it once before
presenting.

## Five minutes

| Time | Do | Show / say |
|---|---|---|
| 0:00 | Reports → **Zakat** | Today's date in both calendars. **Review needed** with one row per thing to do and a button on each: three cash accounts need a share, three properties need a purpose, plus cash coverage and debts. Partner savings is not listed: sharing is not ownership. The card bill is already suggested: *Visa card, from Sure, due 25 November 2026, −100.000 JOD*. |
| 0:40 | **Set share** on Family savings; type `40` in **My share (%)** | The server fills **Your share (JOD)** with 1134.4 and shows *Your share: 1,134.400 JOD (1,600.00 USD)*. Typing an amount works the other way: `709` gives 25%. Answer **No** to bank interest, **Save**: its row leaves the review list. |
| 1:20 | Current account: type `6000` in **Your share (JOD)** (it fills 100%); Shekel wallet: `100` %; **No** interest on both | Each row shows its own currency, balance date and JOD contribution (6,000.000; 1,134.400; 217.750 JOD at PMA's 0.21775). |
| 1:50 | Assets: **Set purpose** → Home: *Personal use*; Family car: *Personal use*; Land plot: *Held for sale*, share `50` % | Home and car say *Not counted*. The land adds 50% of its 1 Oct 2026 valuation: **7,000.000 JOD**. |
| 2:30 | **Yes, it's all here**, then **Yes, that's all** | **Estimated Zakat 356.304 JOD** on 4 Dec 2026: cash 7,352.150 + trade 7,000.000 − debt 100.000 = 14,252.150 JOD × 2.5%. Nisab: *Estimated from 85 g of 24k gold · 2 December 2026*, **7,001.632 JOD**, ✓ **Above Nisab**. The Nisab card reads **203.5% of Nisab**, with one bar of cash (blue) and goods for sale (pink), the debt hatched off its end, the Nisab marked, and *85 g × price per gram = 7,001.632 JOD*. |
| 3:10 | Hawl card, then **Your wealth against Nisab, day by day** | Taken from the records: **Start 20 November 2025 (29 Jumada al-Ula 1447 AH) — First balance recorded in Sure**, **Completes 10 November 2026**, one Hijri year later; the card shows how far through that Hijri year the date is. The chart shows the same story day by day: your wealth (blue) against each day's Nisab (a smooth white or black line), the Hawl start, completion and report date marked, any shortfall below Nisab shaded, and the Hijri months under the dates. Hover it, or focus it and use the arrow keys, for any day's figures in both calendars. A deposit recorded today but dated 10 November would count from 10 November. |
| 3:40 | **View that date** (in the result) | The report moves to 10 Nov 2026. Only coverage and debts are asked again; confirm both. The card bill isn't due yet on 10 Nov, so no debt. **Estimated Zakat 358.989 JOD** with that day's rates and gold (Nisab 7,994.572 JOD); the only reason it is an estimate is the gold-based Nisab. |
| 4:20 | Open **Calculation details** | "1 USD = 0.709 JOD · Published … · Palestine Monetary Authority (via Frankfurter)", the gold formula, the Hawl and Hijri convention, rules R01–R15 with sources. |
| 4:40 | Optional backdated change | Add a 2,000 JOD withdrawal dated 15 Oct 2026 to Current account (or import [`demo/zakat-demo-withdrawal.csv`](demo/zakat-demo-withdrawal.csv)). While the worker rebuilds: **Updating balances**; then the base drops by 2,000 JOD. Delete it to return. |
| 5:00 | Optional: **Add asset** → *Gold*: 120 g, 21k, *Kept as savings*, or **Review past years** in the Hawl card | The gold adds 105 g pure × that day's gold price; *Jewelry I wear* would show *Not counted*. Past years lists each completed Hijri year with its holdings, debts, Nisab, calculation and a green **Record payment**; an earlier year can take a labelled **Estimate**. |

## Values to expect

| Report date | Cash | Trade | Debt due | Base | Nisab (gold) | Result |
|---|---|---|---|---|---|---|
| 4 Dec 2026 (quotes of 2 Dec) | 7,352.150 | 7,000.000 | 100.000 | 14,252.150 | 7,001.632 | Estimated Zakat 356.304 JOD; Hawl completed 10 Nov → "View that date" |
| 10 Nov 2026 (quotes of 10 Nov) | 7,359.540 | 7,000.000 | 0.000 | 14,359.540 | 7,994.572 | Estimated Zakat 358.989 JOD; Hawl completes on the date |

All in JOD. Figures depend on the published quotes for the date; a later
report date uses later quotes.

## If something goes wrong

- **"Getting exchange rates" or "Reading your records" stays**: check the
  worker in the `bin/dev` terminal and that the container can reach
  `api.frankfurter.dev`. Without network, enter an exchange rate under
  Calculation details (it marks the result an estimate). The Nisab itself
  waits for a dated gold price: it cannot be typed in.
- **"Updating balances" stays**: the account sync is queued or failed; use
  the **Sync** button the report shows.
- **Wrong family**: sign out and sign in as `zakat@example.com`.

## Checks run on this branch

| Check | Result |
|---|---|
| Zakat model, controller and request tests, with the demo generator test | 145 runs, 6,700 assertions, 0 failures, 0 errors, 0 skips |
| Zakat system test (browser journey, charts, phone width) | 1 run, 26 assertions, 0 failures, 0 errors, 0 skips (the Reports system tests were last run at `778ebaca0`) |
| Full Rails suite (`PARALLEL_WORKERS=3`) | 20,404 runs, 128,930 assertions, 0 failures, 0 errors, 9 skips (at `778ebaca0`; not rerun since, as asked: only tests related to each change) |
| Users, Preferences and Reports controller tests | 194 runs, 882 assertions, 0 failures, 0 errors, 0 skips |
| RuboCop, erb_lint, Biome, Brakeman | no offenses; no ERB errors; clean; 0 security warnings |

```sh
bin/rails test test/models/zakat_assessment test/models/zakat_assessment_test.rb test/controllers/zakat_reports_controller_test.rb
bin/rails test test/system/zakat_report_test.rb
PARALLEL_WORKERS=3 bin/rails test      # full suite; more workers exhausted the 7.6 GiB Docker VM here
bin/rubocop && bundle exec erb_lint ./app/views/zakat_reports && npx biome check app/javascript/controllers && bin/brakeman --no-pager
```
