# Reads the verified cash for a ZakatAssessment from Sure's own balances, with
# the evidence that each figure can be trusted (spec §15–§16). It sums Sure's
# materialized `Balance#end_cash_balance` rows; it never recalculates a
# balance or keeps a ledger of its own.
#
# For each selected account it requires, on the assessment date:
#   - the account is still in the user's eligible scope (else a generic
#     "review your selection", revealing nothing about the account);
#   - a trusted absolute basis: the latest opening anchor or reconciliation on
#     or before the date, in the account currency, which the stored balance on
#     its own date actually equals;
#   - no balance-affecting entry in another currency from the basis day on;
#   - a stored balance row on or after the basis and on or before the date,
#     carried forward only when no activity falls after it;
#   - a non-negative balance;
#   - balances that cover every write so far (Account::BalanceRevisions).
class ZakatAssessment::CashReader
  Reading = Data.define(:account, :reason, :balance, :balance_date, :basis_date, :basis_kind) do
    def ok? = reason.nil?
    def carried_forward?(as_of) = ok? && balance_date < as_of
  end

  Snapshot = Data.define(:data_status, :readings, :cash_total, :partial, :blocking_reasons, :stale_accounts)

  def initialize(assessment)
    @assessment = assessment
  end

  def snapshot(as_of: assessment.as_of_date)
    with_consistent_read do
      accounts = selected_accounts.to_a
      readings = accounts.map { |account| read(account, as_of) }

      reasons = []
      reasons << :no_accounts_selected if assessment.account_ids.empty?
      reasons << :selection_needs_review if accounts.size < assessment.account_ids.size
      reasons << :currency_mismatch if accounts.any? { |account| account.currency != assessment.currency }
      reasons << :transfer_gap if transfer_gap?(accounts, as_of)
      reasons.concat(readings.reject(&:ok?).map(&:reason))

      ok = readings.select(&:ok?)
      stale_accounts = accounts.reject { |account| account.balances_materialized_revision >= account.balance_inputs_revision }

      Snapshot.new(
        data_status: freshness(stale_accounts),
        readings: readings,
        cash_total: (ok.sum(BigDecimal("0"), &:balance) if ok.any?),
        partial: ok.size != assessment.account_ids.size,
        blocking_reasons: reasons.uniq,
        stale_accounts: stale_accounts
      )
    end
  end

  # The pooled balance on `date`, or nil when any account lacks a trusted
  # reading for it. Used for the Hawl start premise.
  def pool_balance_on(date)
    with_consistent_read do
      accounts = selected_accounts.to_a
      readings = accounts.map { |account| read(account, date) }
      complete = accounts.any? && accounts.size == assessment.account_ids.size && readings.all?(&:ok?)
      readings.sum(BigDecimal("0"), &:balance) if complete
    end
  end

  # Whether the recorded pool reaches zero on any day between the dates, on
  # the days every account has a trusted basis. A day without that evidence
  # proves nothing either way, and is skipped (spec §6.1: a gap in records is
  # not depletion).
  def pool_reaches_zero_between?(from, to)
    return false if from.nil? || to.nil? || to < from

    with_consistent_read do
      series = selected_accounts.map { |account| daily_cash(account, from, to) }
      depleted_day = (from..to).find { |day|
        values = series.map { |by_day| by_day[day] }
        values.all? && values.sum <= 0
      }
      series.any? && depleted_day.present?
    end
  end

  private
    attr_reader :assessment

    def selected_accounts
      assessment.eligible_accounts.where(id: assessment.account_ids)
    end

    def read(account, as_of)
      basis = basis_entry(account, as_of)
      return incomplete(account, :no_balance_basis) if basis.nil?
      return incomplete(account, :foreign_currency_activity) if basis.currency != account.currency
      return incomplete(account, :foreign_currency_activity) if foreign_activity?(account, basis.date, as_of)

      row = account.balances.where(currency: account.currency, date: basis.date..as_of).order(date: :desc).first
      return incomplete(account, :missing_balance) if row.nil?
      return incomplete(account, :unproven_basis) unless basis_reflected?(account, basis, row)
      return incomplete(account, :unreflected_activity) if row.date < as_of && activity_between?(account, row.date, as_of)
      return incomplete(account, :negative_balance) if row.end_cash_balance.negative?

      Reading.new(
        account: account, reason: nil,
        balance: row.end_cash_balance, balance_date: row.date,
        basis_date: basis.date, basis_kind: basis.entryable.kind
      )
    end

    def incomplete(account, reason)
      Reading.new(account: account, reason: reason, balance: nil, balance_date: nil, basis_date: nil, basis_kind: nil)
    end

    # The latest absolute balance on or before the date. Rows Sure generated
    # before the first one (seeded from zero) never count as a basis.
    def basis_entry(account, as_of)
      account.entries
        .where(entryable_type: "Valuation", entryable_id: Valuation.where(kind: %w[opening_anchor reconciliation]).select(:id))
        .where(date: ..as_of)
        .includes(:entryable)
        .order(date: :desc, created_at: :desc)
        .first
    end

    # The stored balance on the basis day must equal the basis amount, or the
    # stored history does not actually start from it.
    def basis_reflected?(account, basis, row)
      basis_row = row.date == basis.date ? row : account.balances.find_by(currency: account.currency, date: basis.date)
      basis_row.present? && basis_row.end_cash_balance == basis.amount
    end

    # The entries Sure's balance calculation uses (Balance::SyncCache): settled,
    # no split parents. Future and pending entries never count here.
    def balance_entries(account)
      account.entries.excluding_pending.excluding_split_parents
    end

    def foreign_activity?(account, from, to)
      balance_entries(account).where(date: from..to).where.not(currency: account.currency).exists?
    end

    def activity_between?(account, after, upto)
      balance_entries(account).where(date: (after + 1)..upto).exists?
    end

    # Spec §15.3: on a day between the two legs of a confirmed transfer
    # between selected accounts, cash is in neither, so the day is incomplete.
    def transfer_gap?(accounts, as_of)
      ids = accounts.map(&:id)
      return false if ids.size < 2

      Transfer.confirmed
        .joins("JOIN entries inflow_entries ON inflow_entries.entryable_type = 'Transaction' AND inflow_entries.entryable_id = transfers.inflow_transaction_id")
        .joins("JOIN entries outflow_entries ON outflow_entries.entryable_type = 'Transaction' AND outflow_entries.entryable_id = transfers.outflow_transaction_id")
        .where(inflow_entries: { account_id: ids }, outflow_entries: { account_id: ids })
        .where("LEAST(inflow_entries.date, outflow_entries.date) <= :as_of AND GREATEST(inflow_entries.date, outflow_entries.date) > :as_of", as_of: as_of)
        .exists?
    end

    # Ready only when every selected account's balances cover its latest
    # write. Otherwise: updating while a sync is under way, failed when the
    # last one failed, stale when nothing is coming.
    def freshness(stale_accounts)
      return :ready if stale_accounts.empty?

      # Any sync under way for the account (or a family sync that will
      # schedule one, as after a CSV publish) means the write is on its way.
      family_syncing = Sync.where(syncable: assessment.user.family).visible.exists?
      syncing_ids = Sync.for_syncables(stale_accounts).visible.pluck(:syncable_id).to_set
      latest = Sync.latest_by_syncable(stale_accounts)

      statuses = stale_accounts.map do |account|
        sync = latest[[ "Account", account.id ]]
        if family_syncing || syncing_ids.include?(account.id)
          :updating
        elsif sync&.failed? || sync&.stale?
          :failed
        else
          :stale
        end
      end

      %i[failed stale updating].find { |status| statuses.include?(status) }
    end

    # Cash per day for an account, carried forward from the last stored row,
    # only from the first trusted basis on.
    def daily_cash(account, from, to)
      first_basis = account.entries
        .where(entryable_type: "Valuation", entryable_id: Valuation.where(kind: %w[opening_anchor reconciliation]).select(:id))
        .minimum(:date)
      return {} if first_basis.nil?

      start = [ first_basis, from ].max
      rows = account.balances.where(currency: account.currency, date: first_basis..to).order(:date).pluck(:date, :end_cash_balance)

      by_day = {}
      index = 0
      last = nil
      (start..to).each do |day|
        while index < rows.size && rows[index].first <= day
          last = rows[index].last
          index += 1
        end
        by_day[day] = last unless last.nil?
      end
      by_day
    end

    # Balances, revisions and entries are read in one snapshot, so a sync
    # finishing mid-read cannot mix old and new figures.
    def with_consistent_read(&block)
      if ActiveRecord::Base.connection.transaction_open?
        yield
      else
        ActiveRecord::Base.transaction(isolation: :repeatable_read, &block)
      end
    end
end
