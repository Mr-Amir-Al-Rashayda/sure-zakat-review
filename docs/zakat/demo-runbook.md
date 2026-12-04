# Zakat report: local demo setup and 5-minute runbook

Everything here is **synthetic**. The accounts, amounts and the 7,000 JOD
Nisab are demo values; no personal financial data is used. The demo needs no
live gold price, exchange rate or network service.

## 1. Start the stack (once)

On Windows, from PowerShell (the checkout lives in WSL Ubuntu at
`~/dev/fts-hackathon/sure`):

```powershell
wsl -d Ubuntu --cd ~/dev/fts-hackathon/sure -- docker compose -p sure_devcontainer -f .devcontainer/docker-compose.yml up -d app
```

```powershell
wsl -d Ubuntu --cd ~/dev/fts-hackathon/sure -- docker exec -it -w /workspace sure_devcontainer-app-1 bin/dev
```

`bin/dev` runs Rails, the Tailwind watcher and **one Sidekiq worker**. Do not
also start the compose `worker` service.

First time only, in a second terminal (migrates, then adds the demo accounts):

```powershell
wsl -d Ubuntu --cd ~/dev/fts-hackathon/sure -- docker exec -w /workspace sure_devcontainer-app-1 bin/rails db:migrate
```

```powershell
wsl -d Ubuntu --cd ~/dev/fts-hackathon/sure -- docker exec -w /workspace sure_devcontainer-app-1 bin/rails demo_data:zakat
```

The base dataset comes from `rake demo_data:default`. `demo_data:zakat` adds
two manual JOD accounts owned by the demo user, through Sure's normal paths,
and the worker builds their balances:

| Account | Opening (1 Dec 2025) | Activity |
|---|---:|---|
| Zakat demo · Current (JOD), checking | 8,000.000 | −1,500 on 10 May 2026 (car repair), +2,000 on 1 Sep (salary), 1,000 transfer to Savings on 20 Nov, +1,500 on 1 Dec |
| Zakat demo · Savings (JOD), savings | 0.000 | +1,000 transfer from Current on 20 Nov |

The pool is 8,000 at the Hawl start (15 Dec 2025), dips to **6,500** in May
(below Nisab, cash remains), and is **10,000** on the due date (4 Dec 2026).

Add `WITH_REPORT=1` to the `demo_data:zakat` command to also save the report
inputs below. For the live demo, leave it off and fill the form on stage.

Sign in at **http://localhost:3000** as `user@example.com` / `Password1!`.

## 2. Inputs to enter on stage

| Field | Value |
|---|---|
| Assessment date | **2026-12-04** |
| Accounts | Zakat demo · Current (JOD), Zakat demo · Savings (JOD) |
| Ownership / coverage / restricted / interest | Yes, I confirm / Yes, it is all here / No / No |
| Nisab | Published figure, **7000**, source "Synthetic demo Nisab (modelled on the 23 Feb 2026 announcement)", date 2026-02-23, applicability ticked |
| Debt due | No eligible due debt |
| Hawl | Start **2025-12-15**, completes **2026-12-04**, Nisab at start: Yes, ran out completely: No, some always remained |

Expected: **Due under the method, 250.000 JOD** (10,000.000 × 2.5%).

## 3. The five minutes

| Time | Show | Say |
|---|---|---|
| 0:00–0:40 | `docs/zakat/README.md` §1 table | Why Palestine first: our first users, and sources we can cite rule by rule. Official Dar al-Ifta and Higher Fatwa Council for Nisab, debt and the lunar Hawl; the independent Council for Fatwa in the Palestinian interior (Fatwa Bank 189) for the cash Hawl rule. The product is "an estimate under a stated method", not a fatwa and not a Ministry calculator. |
| 0:40–1:30 | Reports → **Zakat** → Set up | Personal, opt-in, no religion field. Pick the date and the two JOD accounts. Each confirmation has "I don't know". The Nisab is dated and sourced, never pre-filled; the 7,000 JOD figure is labelled as the 2026 seasonal reference. Point out the "wealth this method cannot read" hint. |
| 1:30–2:30 | Save → the report | Result first: **250.000 JOD, due under PS-CASH-V1**. Breakdown: cash 10,000, debt 0, base 10,000, Nisab 7,000 (published, with source), Hawl completes 4 Dec 2026, rate 2.5%. Accounts table: 9,000 + 1,000 with their balance dates. The May dip to 6,500 kept the due date (R15). Open "Method, assumptions and sources". Optional: Edit setup → debt "Yes, I confirm" 3,000 → **175.000** (T08); set it back. |
| 2:30–4:00 | Backdated change | Account → New transaction: expense **2,000 JOD**, name "Rent (backdated)", date **2026-10-15**. Back to the report: briefly *Updating* if the worker is still running, then **200.000 JOD** (base 8,000). The confirmations stay valid, as only later cash changed. Delete that transaction: back to **250.000**. CSV, same event: Imports → New → Raw Data → Import transactions → Copy & Paste, account *Zakat demo · Current (JOD)*, paste `docs/zakat/demo/zakat-demo-withdrawal.csv`, configure date `date` (YYYY-MM-DD), amount `amount`, *Incomes are negative*, name `name` → publish. The report shows **200.000** again once the worker has rebuilt the balances. |
| 4:00–5:00 | Data gap and permissions | Edit setup → debt "I don't know" → **Incomplete**: the recorded cash is still shown as verified, but there is no amount, and "debt unknown" is the reason. Mention the other gaps the report refuses to guess: a date before the opening balance, a day between two transfer legs, foreign-currency activity, a stale or failed sync. Permissions: only the user's own manual checking or savings accounts; shared, other-member and forged ids are refused generically; the URL has no id. Close with the tests (§10 of the README) and the P1/P2 roadmap. |

Before/after values (all from runs on the demo stack):

| Step | Cash | Result |
|---|---:|---|
| After setup | 10,000.000 | due 250.000 |
| + 2,000 withdrawal dated 15 Oct 2026 | 8,000.000 | due 200.000 |
| Withdrawal deleted | 10,000.000 | due 250.000 |
| Same withdrawal imported by CSV | 8,000.000 | due 200.000 |
| Debt set to "I don't know" | 8,000.000 (verified part) | incomplete, no amount |

To reset between rehearsals, delete the imported "Rent (backdated)"
transaction and set the debt back to "No eligible due debt".

## 4. Discussion points (P0 trade-offs)

- **Why only manual checking and savings?** Each wealth type needs its own
  rules and data (gold purity and purpose, trading versus holding, rent
  versus principal). A narrow scope that is correct and explained beats a
  broad one that guesses (§3, §21).
- **Why ask the user for the Hawl date?** Lunar dates and the start of
  ownership are not in the ledger; `created_at` or 354 days would be
  proxies the sources do not support.
- **Zero versus unknown.** A missing balance, an unknown debt or an
  unconfirmed Nisab never becomes zero; only a recorded zero or a result
  below a published Nisab shows 0.
- **Freshness.** Sure can fold a new write into a sync that has already
  started. A per-account revision, bumped in the write's transaction and
  recorded under the materializer's lock, proves the balances include the
  latest write, deletes included. A missed write triggers one more sync.
- **One opinion per case.** Debt follows Dar al-Ifta's due-debt rule; the
  independent council's one-year-instalment view is documented, not mixed in.
- **AGPL.** This is a modified fork of Sure; see the notice in the README.
  If it is ever served over a network, users must be offered the source of
  the running version.
