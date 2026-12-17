# Zakat live demo runbook

Everything here is synthetic: the family, people, accounts and amounts are
made up for the demo. Do not use a real person's data.

The centrepiece is a **backdated change**. Confirm the debts on the seeded
29 November report, explain two rows, then add a withdrawal dated 15 October.
While Sure rebuilds the balances, the headline reads **Updating your report**.
Compare the revised report with the Hawl ending 10 November, then return
without changing the saved report date.

## Before the demo

```sh
# inside the devcontainer (docker compose project sure_devcontainer), with bin/dev running
bin/rails db:migrate
bin/rails runner 'User.find_by!(email: "zakat@example.com").zakat_assessment&.destroy!'  # start from a fresh report
WITH_REPORT=1 bin/rails demo_data:zakat   # idempotent; WITH_REPORT=1 answers the report's questions
bin/rails demo_data:zakat_history         # optional: 2020-to-today household history for Sure's dashboards
```

`WITH_REPORT=1` creates the report dated **29 November 2026** with every
share and purpose answered and cash coverage confirmed; only the debts are
left to confirm on screen. It also records what the user told the report
about earlier years: the Zakat paid for the Old savings account's two Hawl
years (190 JOD in full, then 100 of 220 JOD), and two years before any
record as their own documented estimates (December 2022, below Nisab;
December 2021, with no Nisab figure). Accounts added by hand to `zakat@example.com`
since seeding (any other manual cash account or asset) are part of the
report too and will show as review rows: delete them, or leave them out on
the report, before presenting.

`demo_data:zakat_history` (idempotent, about 3,000 synthetic entries) adds
the partner's **Household checking**, **Household savings**, **Household
Mastercard**, **Investment portfolio** and a **Car loan** (2022 to 2026), in
USD, shared with Demo User with full control and included in their finances.
Net worth, cash flow, spending, budgets and recurring then have seven years to
show. It also values the home and car from 1 January 2020. The Zakat report
never reads the household accounts (sharing is not ownership) and counts
neither the home nor the car (personal use), so every Zakat figure below
stays as it is.

Sign in at <http://localhost:3000> as **`zakat@example.com` / `Password1!`**
(synthetic credentials from `Demo::ZakatGenerator`), then open
**Reports → Zakat** (`/reports/zakat`) once before presenting: the page
fetches rates and the day-by-day history in the background on first open (a
few seconds, then it refreshes by itself).

In a second tab, open **Current account** in Sure, ready for the backdated
change. If typing it live is risky, keep
[`demo/zakat-demo-withdrawal.csv`](demo/zakat-demo-withdrawal.csv) ready to
import instead.

What the generator creates (family "Zakat demo family", timezone Asia/Hebron):

| Account | Owner | Currency | History | Seeded answer |
|---|---|---|---|---|
| Current account (checking) | Demo User | JOD | 3,000 on 20 Nov 2025; +6,000 "Year-end bonus" 10 Dec 2025; −3,000 "Car repair" 10 May 2026 → 6,000 | 100% mine, no interest |
| Family savings (savings) | Demo User | USD | 4,000 since 20 Nov 2025 | 40% mine, no interest |
| Shekel wallet (checking) | Demo User | ILS | 1,000 since 20 Nov 2025 | 100% mine, no interest |
| Home (property) | Demo User | JOD | 85,000 since 20 Nov 2025 | Personal use |
| Land plot for sale (property) | Demo User | JOD | 12,000 on 20 Nov 2025, revalued 14,000 on 1 Oct 2026 | Held for sale, 50% mine |
| Family car (vehicle) | Demo User | JOD | 9,000 since 20 Nov 2025 | Personal use |
| Visa card (credit card, statement day 5, due day 25) | Demo User | JOD | 100 "Pharmacy" 20 Oct 2026 → billed 5 Nov, due 25 Nov, unpaid | Suggested as a debt |
| Partner savings (savings) | Demo Partner, **shared with Demo User, full control** | JOD | 5,000 | Never part of Demo User's report |
| Old savings account (savings) | Demo User | JOD | 6,500 on 15 Jan 2023; +1,100 15 Jun 2023; −190 "Zakat paid" 10 Jan 2024; +1,390 1 May 2024; −100 "Zakat paid (part)" 5 Jan 2025; −8,700 "Home renovation" 1 Sep 2025 → 0 | 100% mine; empty on the report date, so it adds nothing today |

## Five minutes

These are the expected figures for the synthetic seed and cached quotes
from the recorded dry run. Keep the report dated **29 November 2026**
throughout. The 15 October expense affects both the report and the
completed year, each valued on its own date.

| Time | Do | Show / say |
|---|---|---|
| 0:00 | Reports → **Zakat** | The seeded report, 29 November 2026 in both calendars. **Review needed** has one row left: confirm the debts. The card bill is already suggested: *Visa card, from Sure, due 25 November 2026, −100.000 JOD*. Click the green **Yes, that's all**. |
| 0:20 | The result | **Estimated Zakat 356.194 JOD**. The Hawl completed on 10 November, but this figure is for 29 November. Stay on the report for now. Partner savings is absent because sharing does not establish ownership. |
| 0:30 | The Nisab card | **Eligible wealth 14,247.750 JOD** (*After due debts*) and **Estimated Nisab 7,078.943 JOD** (*85 g of fine gold · 29 November 2026*), then **Above Nisab by 7,168.807 JOD**. Open **How it works**: the explanation, *Gold-based estimate · 29 Nov 2026 · 85 g × 83.282 JOD per gram* and **201% of Nisab**. The 7,000 JOD announcement line is absent: it covers only 23 Feb – 19 Mar 2026. Cash, assets held for sale and debts are itemised under **How this was calculated** (3:10). |
| 0:40 | **How this was calculated** | Show **Cash** of **7,347.750 JOD** before the expense. Open **See inputs and sources** and explain two rows. **Family savings**: "You own 40% of this", 4,000 USD, *1 USD = 0.709 JOD · Palestine Monetary Authority, 29 November 2026*, **1,134.400 JOD**. **Land plot for sale**: "Included because you hold it for resale. You own 50% of this.", your valuation of 14,000 JOD on 1 October 2026, **7,000.000 JOD**; the home and car say "Excluded because you use it personally." Close both disclosures. |
| 1:20 | **The backdated change** (second tab) | Current account → new transaction: expense **2,000 JOD**, "Rent (backdated)", dated **15 October 2026** (or import the CSV). Say: this happened six weeks ago and was only recorded today. |
| 1:50 | Back on the 29 November report | During the rebuild, look for **Updating your report** and “Sure is updating balances after a recent change.” Once the report refreshes, **Estimated Zakat** falls to **306.194 JOD**. No answers need to be entered again. |
| 2:30 | Open **Hawl dates and calendar**, then **Your wealth against Nisab, day by day** | The Hawl started on **20 November 2025** and completed on **10 November 2026**. Hover or use the arrow keys to show the drop on 15 October. Wealth stays above Nisab. Point out the separate markers for **Hawl completes** (10 November) and **Report date** (29 November). |
| 3:10 | Reopen **How this was calculated** | Show the **29 November** figures after the withdrawal. Cash **5,347.750 JOD** + assets held for sale **7,000.000 JOD** − eligible debts **100.000 JOD** = eligible wealth **12,247.750 JOD**. **Estimated Zakat at 2.5%** is **306.194 JOD**. Point out the earlier Hawl completion date. Show the dated rates, gold formula and rules under **See inputs and sources**, then close the disclosure. |
| 3:40 | In the result, select **Review the Hawl ending 10 November 2026** | This opens that year in Past Years and keeps the saved report date at 29 November. If the link is unavailable, use **Review past years** in the report header and select **Year to 10 November 2026**. Show **Estimated** and **Unpaid**. Open **Calculation from Sure records**. The card bill was due on 25 November, so no debt was deducted on 10 November. Compare the **Eligible base** of **12,359.540 JOD** with the **Nisab** of **7,994.572 JOD**. The withdrawal reduced this year's estimate from **358.989 JOD** to **308.989 JOD**. |
| 4:10 | Choose the older years in the list | Each click swaps the year in place. Kept although the money ran out in between: **4 January 2024** (records begin on its first day) Estimated, 190.000 JOD, **Paid**; **24 December 2024** Estimated, 220.000 JOD, **Partly paid**, 120.000 remaining. Each has its own chart; the Zakat paid in January 2024 shows as a small step down. Further down the list, the two estimates: **20 December 2022** **Below Nisab** (3,200 against 3,490, no Zakat due) and **30 December 2021** **Needs review** (no Nisab figure, so *Open for review*). |
| 4:30 | Select **Year to 10 November 2026** again | Enter **308.989 JOD** with today's date and select **Record payment**. Show **Paid** and **100% paid**. Alternatively, 100 JOD shows **Partly paid**, 32% paid and 208.989 JOD remaining. Select **Back to Zakat** at the top and confirm the report still shows **29 November 2026** and **306.194 JOD**. |

Backup, if there is time: **Add asset** → *Gold*, 120 g, 21k, *Kept as
savings* adds 105 g pure × that day's gold price; **Add cash held
elsewhere** opens Sure's own Add account flow and comes back to the report
with the new account under *New accounts*. Delete the backdated withdrawal
to return to the seeded figures.

## Values to expect

From a dry run on the seeded data with the cached quotes (all in JOD):

| View | Cash | Trade | Debt due | Base | Nisab (gold) | Result |
|---|---|---|---|---|---|---|
| Report, 29 Nov 2026, seeded | 7,347.750 | 7,000.000 | 100.000 | 14,247.750 | 7,078.943 | Estimated Zakat 356.194 |
| Report, 29 Nov 2026, after the 15 Oct withdrawal | 5,347.750 | 7,000.000 | 100.000 | 12,247.750 | 7,078.943 | Estimated Zakat 306.194 |
| Past year to 10 Nov 2026, seeded | 7,359.540 | 7,000.000 | 0.000 | 14,359.540 | 7,994.572 | Estimated, 358.989 |
| Past year to 10 Nov 2026, after the withdrawal | 5,359.540 | 7,000.000 | 0.000 | 12,359.540 | 7,994.572 | Estimated, 308.989 |
| Past year to 24 Dec 2024 | 8,800.000 | 0.000 | 0.000 | 8,800.000 | 5,072.484 | Estimated, 220.000; 100.000 paid → Partly paid |
| Past year to 4 Jan 2024 | 7,600.000 | 0.000 | 0.000 | 7,600.000 | 3,964.137 | Estimated, 190.000; 190.000 paid → Paid |
| Estimate to 20 Dec 2022 | 3,200.000 | | 0.000 | 3,200.000 | 3,490.000 (given) | Below Nisab, no Zakat due |
| Estimate to 30 Dec 2021 | 5,000.000 | | 0.000 | 5,000.000 | none given | Needs review, not worked out |

Figures depend on the published quotes for each date; a later report date
uses later quotes.

## If something goes wrong

- **Updating your report** stays on screen. Check the message below it.
  - **“Sure is updating balances after a recent change.”** Check the worker
    in the `bin/dev` terminal. If the report switches to **Review needed**
    and offers **Sync Current account**, select it to retry the sync.
  - **“Sure is gathering the exchange rates and gold prices this report needs.”**
    Check that the container can reach `api.frankfurter.dev`. If the report
    later shows **Review needed** for a missing currency rate, look for
    **Enter rate** under **How this was calculated → See inputs and sources**.
    A manual rate makes the result an estimate. The Nisab still needs a
    dated gold price and cannot be entered manually.
- **More review rows than expected**: accounts or assets added by hand since
  seeding; leave them out on the report or delete them.
- **Wrong family**: sign out and sign in as `zakat@example.com`.

## Checks run on this branch

Local runs on a developer machine on 15 December 2026, each against a fresh
test database; these are not CI results. The runs overlap, so their totals
are not added together.

| Check | Scope | Result |
|---|---|---|
| Full Rails suite (`bin/rails test`) | Default Rails test suite (`bin/rails test`), excluding browser system tests, on the tree of commit `814331481`, with parallel workers and `TZ=UTC` | 20,469 runs, 129,429 assertions, 0 failures, 0 errors, 22 skips |
| Zakat browser tests (`test/system/zakat_report_test.rb`) | The Zakat system tests in headless Chrome, on the same application and test code as `814331481`, before its documentation changes | 9 runs, 193 assertions, 0 failures, 0 errors, 0 skips |
| Focused Zakat tests | The Zakat controller, model and demo-generator tests and the i18n test, on the same tree as the browser tests | 204 runs, 8,034 assertions, 0 failures, 0 errors, 4 skips |
| Lint and security | RuboCop and erb_lint on the two files that round changed (`test/system/zakat_report_test.rb`, `app/views/zakat_reports/_result.html.erb`); Brakeman on the whole app. Biome was not rerun: that round changed no JavaScript | RuboCop: no offenses; erb_lint: no errors; Brakeman: 0 security warnings (it lists one obsolete ignore entry) |

Regression tests that pin the fixes in this round: a past year with no
Nisab for its last day is **Needs review** with no amount, never Nothing due
(model and page); a card bill due at an earlier anniversary stays in that
year after it is paid; a foreign-currency debt uses each anniversary's rate;
a year completed before a later depletion is kept; an unknown opening is
not a verified zero; silver at its own Nisab, a grazing herd and jewelry
beyond custom put **Review needed** ahead of the headline, naming the asset. Then: gold or silver is left out before it was held, and a price entered for a later date is never used (gold takes the day's published price, silver needs a dated price); the Hawl starts from eligible cash without its bank interest (8,000 with 2,000 of interest is 6,000, below a 7,000 Nisab) and says the interest timing needs review; a corrected completion date is the year's end in past years and its payments move with it; property used for work is not counted; the Nisab card's figures, comparison and **How it works** percentage (above Nisab, below it and unavailable, and kept open through a refresh), and **Review past years** once in the report header, are checked in the browser.

```sh
TZ=UTC bin/rails test                  # full suite without system tests; PARALLEL_WORKERS=3 if a small Docker VM runs out of memory
bin/rails test test/system/zakat_report_test.rb
bin/rails test test/controllers/zakat_reports_controller_test.rb test/models/zakat_assessment_test.rb test/models/zakat_assessment test/models/demo/zakat_generator_test.rb test/i18n_test.rb
bin/rubocop && bundle exec erb_lint ./app/views/zakat_reports && npx biome check app/javascript/controllers && bin/brakeman --no-pager   # wider than the lint run above
```
