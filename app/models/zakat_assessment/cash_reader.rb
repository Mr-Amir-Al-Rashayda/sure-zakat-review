# Reads the verified cash in each account included in a Zakat report from
# Sure's own balances, in the account's own currency, with the evidence that
# each figure can be trusted (spec §15–§16). It reads Sure's materialized
# `Balance#end_cash_balance` rows; it never recalculates a balance, converts
# a currency or keeps a ledger of its own. Shares and conversion happen later,
# in ZakatAssessment::Evaluation.
#
# For each included account it requires, on the date:
#   - the account is still in the user's eligible scope (else a generic
#     "review your selection", revealing nothing about the account);
#   - a trusted absolute basis: the latest opening anchor or reconciliation on
#     or before the date, in the account currency, which the stored balance on
#     its own date actually equals;
#   - no balance-affecting entry in another currency from the basis day on
#     (Sure cannot show which dated rate such an entry was booked at);
#   - a stored balance row on or after the basis and on or before the date,
#     carried forward only when no activity falls after it;
#   - a non-negative balance;
#   - balances that cover every write so far (Account::BalanceRevisions).
class ZakatAssessment::CashReader
  Reading = Data.define(:account, :reason, :balance, :balance_date, :basis_date, :basis_kind) do
    def ok? = reason.nil?
    def carried_forward?(as_of) = ok? && balance_date < as_of
  end

  Snapshot = Data.define(:readings, :selection_needs_review, :transfer_gap)

  def initialize(assessment)
    @assessment = assessment
  end

  def snapshot(as_of: assessment.as_of_date)
    with_consistent_read do
      accounts = selected_accounts
      Snapshot.new(
        readings: accounts.map { |account| read(account, as_of) },
        selection_needs_review: accounts.size < assessment.included_account_ids.size,
        transfer_gap: transfer_gap?(accounts, as_of)
      )
    end
  end

  # The included accounts the user may still read, in name order.
  def selected_accounts
    @selected_accounts ||= assessment.eligible_accounts
      .where(id: assessment.included_account_ids)
      .includes(:accountable)
      .alphabetically
      .to_a
  end

  # Each included account's trusted balance on `date`, nil where there is
  # none. Used for the Hawl start premise.
  def balances_on(date)
    with_consistent_read do
      selected_accounts.to_h { |account| [ account.id, read(account, date).balance ] }
    end
  end

  # Cash per account per day between the dates, carried forward from the
  # last stored row, only from each account's first trusted basis on.
  def daily_balances(from, to)
    return {} if from.nil? || to.nil? || to < from

    with_consistent_read do
      selected_accounts.to_h { |account| [ account.id, daily_cash(account, from, to) ] }
    end
  end

  # One cash account's trusted reading on a date, included or not (for the
  # drawer's share calculator).
  def read_on(account, as_of)
    with_consistent_read { read(account, as_of) }
  end

  # For the Hawl: each account's value per day, where the money is taken to
  # have entered the account on the date Sure records for it (its first
  # balance, and every entry on its own date). Before its first recorded
  # balance an account held nothing. Cash accounts use cash balances,
  # properties and vehicles their full (valued) balance.
  def daily_values(accounts, from, to)
    return {} if from.nil? || to.nil? || to < from

    with_consistent_read do
      accounts.to_h do |account|
        column = asset?(account) ? :end_balance : :end_cash_balance
        [ account.id, daily_series(account, from, to, column) ]
      end
    end
  end

  # The first day each account has a recorded balance.
  def first_recorded_dates(accounts)
    accounts.to_h { |account| [ account.id, basis_scope(account).minimum(:date) || account.entries.where(entryable_type: "Valuation").minimum(:date) ] }
  end

  # A property's or vehicle's value on the date from Sure's own valuations:
  # the latest valuation on or before it, and the stored balance built from
  # it. Without one the value is missing, never zero.
  def read_asset(account, as_of)
    valuation = account.entries.where(entryable_type: "Valuation", date: ..as_of).includes(:entryable).order(date: :desc, created_at: :desc).first
    return incomplete(account, :missing_valuation) if valuation.nil?
    return incomplete(account, :foreign_currency_activity) if valuation.currency != account.currency

    row = account.balances.where(currency: account.currency, date: valuation.date..as_of).order(date: :desc).first
    return incomplete(account, :missing_valuation) if row.nil?
    return incomplete(account, :negative_balance) if row.end_balance.negative?

    Reading.new(account: account, reason: nil, balance: row.end_balance, balance_date: valuation.date,
                basis_date: valuation.date, basis_kind: valuation.entryable.kind)
  end

  # Balances behind their latest write, among the included accounts and the
  # liability accounts the debts are read from; and whether that is because
  # a sync is under way, failed, or nothing is coming.
  def freshness(extra_accounts = [])
    stale_accounts = (selected_accounts + extra_accounts).reject(&:balances_cover_inputs?)
    return [ :ready, [] ] if stale_accounts.empty?

    # Any sync under way for the account (or a family sync that will schedule
    # one, as after a CSV publish) means the write is on its way.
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

    [ %i[failed stale updating].find { |status| statuses.include?(status) }, stale_accounts ]
  end

  private
    attr_reader :assessment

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

    def basis_scope(account)
      account.entries.where(entryable_type: "Valuation", entryable_id: Valuation.where(kind: %w[opening_anchor reconciliation]).select(:id))
    end

    # The latest absolute balance on or before the date. Rows Sure generated
    # before the first one (seeded from zero) never count as a basis.
    def basis_entry(account, as_of)
      basis_scope(account).where(date: ..as_of).includes(:entryable).order(date: :desc, created_at: :desc).first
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
    # between included accounts, the cash is in neither, so the day is
    # incomplete. A transfer between them never adds cash by itself.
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

    def asset?(account)
      %w[Property Vehicle OtherAsset].include?(account.accountable_type)
    end

    # Values per day from the stored rows, zero before the account's first
    # recorded balance, carried forward between rows.
    def daily_series(account, from, to, column)
      first = asset?(account) ? account.entries.where(entryable_type: "Valuation").minimum(:date) : basis_scope(account).minimum(:date)
      return (from..to).index_with { BigDecimal("0") } if first.nil? || first > to

      rows = account.balances.where(currency: account.currency, date: first..to).order(:date).pluck(:date, column)
      index = 0
      last = nil
      (from..to).index_with do |day|
        next BigDecimal("0") if day < first

        while index < rows.size && rows[index].first <= day
          last = rows[index].last
          index += 1
        end
        last
      end
    end

    def daily_cash(account, from, to)
      first_basis = basis_scope(account).minimum(:date)
      return {} if first_basis.nil?

      start = [ first_basis, from ].max
      return {} if start > to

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
