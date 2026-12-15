class Balance::Materializer
  # Upsert in chunks so that the intermediate attribute-hash array doesn't sit
  # in memory alongside the full @balances array. Reduces peak RSS during sync
  # for accounts with multi-year history.
  PERSIST_BATCH_SIZE = 2_000

  attr_reader :account, :strategy, :security_ids

  def initialize(account, strategy:, security_ids: nil, window_start_date: nil)
    @account = account
    @strategy = strategy
    @security_ids = security_ids
    @requested_window_start_date = window_start_date
  end

  def materialize_balances
    Balance.transaction do
      # Every materialization of an account -- a sync, or a lot edit's
      # restatement -- locks the account row before writing anything, so two of
      # them serialise in one lock order rather than deadlocking on each other's
      # holding rows.
      account.lock!
      # Read under the lock: a write that bumps the counter after this point
      # waits for this transaction, so it is never counted as covered.
      covered_revision = account.balance_inputs_revision
      @window_start_date = effective_window_start_date(covered_revision)
      materialize_holdings
      calculate_balances

      Rails.logger.info("Persisting #{@balances.size} balances")
      persist_balances

      purge_stale_balances

      if strategy == :forward
        update_account_info
      end

      account.update_columns(balances_materialized_revision: covered_revision)
    end
  end

  private
    # A forward window seeds from the stored balance on the day before it,
    # which holds only while the stored history covers every committed write.
    # A running sync keeps the window it started with, so a write dated before
    # that window can commit after it was chosen. While any revision is
    # uncovered, this run replays the whole history before certifying it.
    def effective_window_start_date(covered_revision)
      return @requested_window_start_date unless strategy == :forward && @requested_window_start_date
      return @requested_window_start_date if account.balances_materialized_revision >= covered_revision

      Rails.logger.info("Balance inputs changed after revision #{account.balances_materialized_revision}, recalculating in full instead of from #{@requested_window_start_date}")
      nil
    end

    def materialize_holdings
      @holdings = Holding::Materializer.new(account, strategy: strategy, security_ids: security_ids).materialize_holdings
    end

    def update_account_info
      # Query fresh balance from DB to get generated column values.
      # Excludes future-dated rows defensively: purge_stale_balances should
      # already remove any balance row beyond the freshly calculated range,
      # but if a scheduled (future-dated) row ever survives (e.g. a race
      # between overlapping incremental syncs), account.balance must never
      # surface it as the *current* balance. See Entry#scheduled?.
      current_balance = account.balances
        .where(currency: account.currency)
        .where(date: ..Date.current)
        .order(date: :desc)
        .first

      if current_balance
        calculated_balance = current_balance.end_balance
        calculated_cash_balance = current_balance.end_cash_balance
      else
        # Fallback if no balance exists
        calculated_balance = 0
        calculated_cash_balance = 0
      end

      Rails.logger.info("Balance update: cash=#{calculated_cash_balance}, total=#{calculated_balance}")

      account.update!(
        balance: calculated_balance,
        cash_balance: calculated_cash_balance
      )
    end

    def calculate_balances
      @balances = calculator.calculate
    end

    def persist_balances
      current_time = Time.now
      @balances.each_slice(PERSIST_BATCH_SIZE) do |slice|
        account.balances.upsert_all(
          slice.map { |b| b.to_h.except(:account).transform_keys(&:to_s).merge("updated_at" => current_time) },
          unique_by: %i[account_id date currency]
        )
      end
    end

    def purge_stale_balances
      if @balances.empty?
        # In incremental forward-sync, even when no balances were calculated for the window
        # (e.g. window_start_date is beyond the last entry), purge stale tail records that
        # now fall beyond the prior-balance boundary so orphaned future rows are cleaned up.
        if strategy == :forward && calculator.incremental? && calculator.calculation_start_date <= @window_start_date - 1
          deleted_count = account.balances.delete_by(
            "date < ? OR date > ?",
            calculator.calculation_start_date,
            @window_start_date - 1
          )
          Rails.logger.info("Purged #{deleted_count} stale balances") if deleted_count > 0
        end
        return
      end

      oldest_balance, newest_balance = @balances.minmax_by(&:date)
      newest_calculated_balance_date = newest_balance.date

      # In incremental forward-sync mode the calculator only recalculates from
      # window_start_date onward, so balances before that date are still valid.
      # Use calculation_start_date as the lower purge bound to preserve them —
      # this is the same lower bound the calculator uses, so pre-anchor balances
      # (from entries dated before the opening anchor) are not deleted.
      # We ask the calculator whether it actually ran incrementally — it may have
      # fallen back to a full recalculation, in which case we use the normal bound.
      oldest_valid_date = if strategy == :forward && calculator.incremental?
        calculator.calculation_start_date
      else
        oldest_balance.date
      end

      deleted_count = account.balances.delete_by("date < ? OR date > ?", oldest_valid_date, newest_calculated_balance_date)
      Rails.logger.info("Purged #{deleted_count} stale balances") if deleted_count > 0
    end

    def calculator
      @calculator ||= if strategy == :reverse
        Balance::ReverseCalculator.new(account)
      else
        Balance::ForwardCalculator.new(account, window_start_date: @window_start_date)
      end
    end
end
