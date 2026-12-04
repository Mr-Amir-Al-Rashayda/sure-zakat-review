# Builds a Zakat report on read, in one consistent database snapshot:
#
#   each included account  native balance (CashReader)
#                          × the user's dated share
#                          − restricted funds and unseparated interest in it
#                          → eligible cash in its own currency
#                          × the dated rate to JOD (Rates)
#   debts due and unpaid   from Sure's records and the user (DebtReader),
#                          × the user's share, × the dated rate to JOD
#   Nisab in JOD           published, gold-based estimate, or the user's
#   Hawl                   one Hijri year from its start
#
# then hands the JOD totals to Policy. Amounts are summed unrounded; nothing
# here is persisted. A reason is kept with what it is about (an account, a
# currency, a debt, the Nisab, the Hawl...) so the report can show the fix
# right next to it.
class ZakatAssessment::Evaluation
  Reason = Data.define(:key, :subject)

  AccountLine = Data.define(:choice, :account, :reading, :share, :owned, :restricted, :interest, :eligible, :quote, :eligible_jod, :reason) do
    def ok? = reason.nil?
    def native_currency = account.currency
  end

  DebtLine = Data.define(:line, :quote, :owed_jod) do
    delegate :key, :kind, :status, :account, :name, :amount, :currency, :share, :due_on, :reason, :item, :owed, to: :line
  end

  Suggestion = Data.define(:date, :earliest_in_records, :nisab_amount, :nisab_kind)

  attr_reader :assessment, :today, :account_lines, :debt_lines, :nisab, :hawl, :result,
              :reasons, :data_status, :stale_accounts, :undecided_accounts, :hawl_suggestion

  class << self
    # What the user confirmed about debts: every line that counts, or that
    # was left out, with its figure. A new, removed or changed line asks for
    # the debts confirmation again; nothing else does.
    def debts_fingerprint(lines)
      parts = lines.select { |line| %i[due excluded].include?(line.status) }.map do |line|
        [ line.key, line.status, line.amount&.to_s("F"), line.currency, line.share.to_s("F") ].join("|")
      end
      Digest::SHA256.hexdigest(parts.sort.join("\n"))
    end
  end

  def initialize(assessment, today:)
    @assessment = assessment
    @today = today
    with_consistent_read { compute }
  end

  def rates
    @rates ||= ZakatAssessment::Rates.new(assessment, today: today)
  end

  def cash_reader
    @cash_reader ||= ZakatAssessment::CashReader.new(assessment)
  end

  def debt_reader
    @debt_reader ||= ZakatAssessment::DebtReader.new(assessment)
  end

  def as_of = assessment.as_of_date

  # Pairs and dates ZakatRatesJob should fetch for this report.
  def missing_quotes
    rates.missing
  end

  def needs_rate_series?
    hawl_suggestion_wanted? && @suggestion_status == :pending
  end

  def suggestion_window
    @suggestion_window
  end

  def suggestion_currencies
    (account_lines.map(&:native_currency) + [ ZakatAssessment::Rates::GOLD ]).uniq - [ ZakatAssessment::Rates::TARGET ]
  end

  # The part of the cash already verified, for a report still under review.
  def known_cash_total
    account_lines.select(&:ok?).sum(BigDecimal("0")) { |line| line.eligible_jod }
  end

  def known_debt_total
    debt_lines.select { |line| line.status == :due && line.owed_jod }.sum(BigDecimal("0"), &:owed_jod)
  end

  def debts_fingerprint
    self.class.debts_fingerprint(debt_lines.map(&:line))
  end

  def debts_confirmed?
    assessment.debts_confirmed?(debts_fingerprint)
  end

  def quotes_used
    @quotes_used ||= (account_lines.filter_map(&:quote) + debt_lines.filter_map(&:quote) + [ nisab&.gold_quote ].compact)
      .reject { |quote| quote.status == :same }
      .uniq { |quote| [ quote.base, quote.requested_on ] }
  end

  def reasons_for(subject)
    reasons.select { |reason| reason.subject == subject }
  end

  # Only when the user has no eligible account at all; accounts that are all
  # left out stay on the page so they can be added back.
  def no_accounts?
    account_lines.empty? && undecided_accounts.empty? && !assessment.eligible_accounts.exists?
  end

  private
    def compute
      snapshot = cash_reader.snapshot
      @data_status, @stale_accounts = cash_reader.freshness(debt_reader.liability_accounts)
      @undecided_accounts = assessment.undecided_accounts.to_a
      @reasons = []

      @account_lines = snapshot.readings.map { |reading| account_line(reading) }
      @debt_lines = debt_reader.lines.map { |line| debt_line(line) }
      @nisab = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve
      @hawl = evaluate_hawl
      @hawl_suggestion = suggest_hawl_start if hawl_suggestion_wanted?

      collect_reasons(snapshot)
      @result = ZakatAssessment::Policy.new(policy_input).result
    end

    # --- Cash -------------------------------------------------------------

    def account_line(reading)
      account = reading.account
      choice = assessment.choice_for(account)
      share = choice.ownership_applies_on?(as_of) ? choice.share_fraction : nil

      # A balance behind its latest write is never shown as verified.
      not_current = :balance_not_current if @stale_accounts.include?(account)
      reason = not_current || reading.reason || ownership_reason(choice) || adjustment_reason(choice)
      owned = reading.balance && share ? reading.balance * share : nil
      # Amounts set aside only apply to a share the user actually holds.
      holds_share = share.nil? || share.positive?
      restricted = choice.restricted_present? && holds_share ? choice.restricted_amount : BigDecimal("0")
      interest = choice.interest_present? && holds_share ? choice.interest_amount : BigDecimal("0")

      if reason.nil? && owned && restricted.to_d + interest.to_d > owned
        reason = :adjustments_exceed_share
      end

      eligible = owned - restricted.to_d - interest.to_d if reason.nil? && owned
      quote = rates.quote(account.currency, on: as_of) if share.nil? || share.positive?
      reason ||= rate_reason(quote) if eligible&.positive?

      eligible_jod = if reason.nil? && eligible
        eligible.zero? ? BigDecimal("0") : eligible * quote.rate
      end

      AccountLine.new(
        choice: choice, account: account, reading: reading, share: share, owned: owned,
        restricted: restricted, interest: interest, eligible: eligible, quote: quote,
        eligible_jod: eligible_jod, reason: reason
      )
    end

    def ownership_reason(choice)
      return :ownership_unanswered if choice.ownership.nil?
      return :ownership_unknown if choice.not_sure?
      return :ownership_not_for_date unless choice.ownership_applies_on?(as_of)

      nil
    end

    # Restricted funds and interest matter only for cash that is the user's.
    def adjustment_reason(choice)
      return nil if choice.none_mine? || choice.share_fraction&.zero?

      if choice.restricted_status.nil? || choice.interest_status.nil?
        :details_unanswered
      elsif choice.restricted_unknown?
        :restricted_unknown
      elsif choice.restricted_present? && choice.restricted_amount.nil?
        :restricted_amount_missing
      elsif choice.interest_unknown?
        :interest_unknown
      elsif choice.interest_present? && choice.interest_amount.nil?
        :interest_amount_missing
      end
    end

    def rate_reason(quote)
      return nil if quote.nil? || quote.usable?

      quote.pending? ? :rate_pending : :"rate_#{quote.status}"
    end

    # --- Debts ------------------------------------------------------------

    def debt_line(line)
      quote = rates.quote(line.currency, on: as_of) if line.status == :due && line.owed&.positive?
      owed_jod = if line.status == :due && line.owed
        line.owed.zero? ? BigDecimal("0") : (quote&.usable? ? line.owed * quote.rate : nil)
      end
      DebtLine.new(line: line, quote: quote, owed_jod: owed_jod)
    end

    def debt_total
      return nil if debt_lines.any? { |line| %i[review pending].include?(line.status) }
      return nil if debt_lines.any? { |line| line.status == :due && line.owed_jod.nil? }

      known_debt_total
    end

    # --- Hawl -------------------------------------------------------------

    # Spec §6. The Hawl counts from the user's start date (or the restart
    # after all cash ran out) to one Hijri year later; a dip below Nisab with
    # some cash left does not reset it.
    def evaluate_hawl
      start = assessment.hawl_cycle_start
      return ZakatAssessment::Policy::Hawl.unknown if start.nil?

      due = assessment.hawl_due_date_in_use
      return ZakatAssessment::Policy::Hawl.unknown if due.nil?
      hawl = ->(status) { ZakatAssessment::Policy::Hawl.new(status: status, start_date: start, due_date: due) }

      # "Not sure" whether all cash ran out keeps the dates on screen and asks
      # exactly that question.
      if assessment.hawl_unknown?
        @continuity = :user
        return hawl.(:needs_confirmation)
      end
      # A start not confirmed against Sure's records, or whose records have
      # changed since, is asked again before anything is said about the year.
      return hawl.(:needs_confirmation) if start_premise_changed?
      return hawl.(:in_progress) if as_of < due
      return hawl.(:needs_confirmation) unless continuity_established?(start, due)

      as_of == due ? hawl.(:complete) : hawl.(:past_due)
    end

    # The balances on the start date were recorded when the user confirmed
    # it. A correction that changed them asks for the start again; one that
    # only moved later cash leaves it standing.
    def start_premise_changed?
      return false if assessment.hawl_depleted?

      recorded = assessment.hawl_start_evidence
      return true if recorded.blank?

      current = cash_reader.balances_on(assessment.hawl_start_date).transform_keys(&:to_s)
      ids = (current.keys + recorded.keys).uniq
      ids.any? do |id|
        before = recorded[id].nil? ? nil : BigDecimal(recorded[id].to_s)
        before != current[id]
      end
    end

    # Whether some of the user's cash remained through the whole cycle. The
    # records prove it when they cover every day with some cash in them
    # (cash outside Sure only adds to that). A day the records show at zero
    # proves nothing on its own: the user is asked. Otherwise the user's own
    # answer stands.
    def continuity_established?(start, due)
      period = start..[ due, as_of ].min
      daily = cash_reader.daily_balances(period.first, period.last)
      choices = account_lines.to_h { |line| [ line.account.id, line.choice ] }
      share_on = ->(id, day) { choices[id]&.ownership_applies_on?(day) ? choices[id].share_fraction : nil }

      covered = daily.any? && period.all? do |day|
        daily.all? { |id, by_day| !by_day[day].nil? && !share_on.(id, day).nil? }
      end
      zero_days = period.select do |day|
        daily.any? && daily.all? { |id, by_day| by_day[day] && share_on.(id, day) && (by_day[day] * share_on.(id, day)).zero? }
      end
      # The user answered "No" after seeing the days up to this date; a zero
      # recorded later asks again.
      confirmed_through = assessment.hawl_not_depleted? ? assessment.hawl_continuity_confirmed_through : nil
      unconfirmed_zero = zero_days.find { |day| confirmed_through.nil? || day > confirmed_through }

      @continuity = if zero_days.any? then :zero_recorded
      elsif covered then :records
      else :user
      end
      @zero_day = unconfirmed_zero || zero_days.first

      case @continuity
      when :records then true
      when :zero_recorded then unconfirmed_zero.nil?
      else assessment.hawl_not_depleted? || assessment.hawl_depleted?
      end
    end

    public def continuity = @continuity
    public def zero_day = @zero_day

    def hawl_suggestion_wanted?
      assessment.hawl_start_date.nil?
    end

    # The earliest day the records show the user's eligible cash at or above
    # that day's Nisab, after the last day they show it all gone. Only days
    # with a trusted balance, share and rate for every included account count.
    # Debts on those days are not deducted (see docs/zakat, "Known limits").
    def suggest_hawl_start
      lines = account_lines
      @suggestion_status = :unavailable
      return nil if lines.empty? || lines.any? { |line| line.share.nil? }

      daily = cash_reader.daily_balances(as_of - 400, as_of)
      starts = daily.values.filter_map { |by_day| by_day.keys.min }
      return nil if starts.size != lines.size

      from = starts.max
      @suggestion_window = [ from, as_of ]
      fx = lines.map(&:native_currency).uniq.to_h { |currency| [ currency, rates.daily(currency, from: from, to: as_of) ] }
      gold = rates.daily(ZakatAssessment::Rates::GOLD, from: from, to: as_of)
      series = fx.merge(ZakatAssessment::Rates::GOLD => gold).except(ZakatAssessment::Rates::TARGET)
      unfetched = series.keys.reject { |base| ZakatAssessment::Rates.series_fetched?(base, from, as_of) }
      if unfetched.any?
        @suggestion_status = :pending
        return nil
      end

      totals = (from..as_of).index_with do |day|
        lines.sum(BigDecimal("0")) do |line|
          balance = daily.dig(line.account.id, day)
          rate = fx.dig(line.native_currency, day)
          break nil if balance.nil? || rate.nil? || !line.choice.ownership_applies_on?(day)

          balance * line.share * rate
        end
      end

      last_zero = totals.select { |_day, total| total&.zero? }.keys.max
      candidates = totals.select { |day, total| total && (last_zero.nil? || day > last_zero) }
      first_evidence = totals.find { |_day, total| total }&.first

      date, = candidates.find do |day, total|
        threshold = nisab_on(day, gold)
        threshold && total >= threshold
      end
      if date.nil?
        @suggestion_status = :none
        return nil
      end

      @suggestion_status = :ready
      publication = ZakatAssessment::Nisab.publication_for(date)
      Suggestion.new(date: date, earliest_in_records: date == first_evidence,
                     nisab_amount: nisab_on(date, gold), nisab_kind: publication ? :published : :gold_estimate)
    end

    public def suggestion_status = @suggestion_status

    def nisab_on(day, gold)
      publication = ZakatAssessment::Nisab.publication_for(day)
      return publication.amount if publication

      price = gold[day]
      price && ZakatAssessment::Nisab.from_gold_price_per_gram(price / ZakatAssessment::Nisab::GRAMS_PER_TROY_OUNCE)
    end

    # --- Reasons ----------------------------------------------------------

    def collect_reasons(snapshot)
      add(:no_accounts, :accounts) if account_lines.empty? && !snapshot.selection_needs_review
      add(:selection_needs_review, :accounts) if snapshot.selection_needs_review
      add(:new_accounts, :accounts) if undecided_accounts.any?
      add(:transfer_gap, :accounts) if snapshot.transfer_gap

      account_lines.reject(&:ok?).each do |line|
        add(line.reason, line.account) unless %i[rate_pending balance_not_current].include?(line.reason)
      end

      add(:coverage_unconfirmed, :coverage) unless assessment.coverage_confirmed?

      debt_lines.select { |line| line.status == :review }.each { |line| add(:debt_review, line) }
      debt_lines.select { |line| line.status == :due && line.owed_jod.nil? && line.quote && !line.quote.pending? }.each do |line|
        add(:"rate_#{line.quote.status}", line)
      end
      unless debts_confirmed?
        changed = assessment.debts_confirmed_on == as_of && assessment.debts_confirmed_fingerprint.present?
        add(changed ? :debts_changed : :debts_unconfirmed, :debts)
      end

      add(:nisab_missing, :nisab) if nisab.status == :missing
      add(:balances_behind, :balances) if %i[stale failed].include?(data_status)
    end

    def add(key, subject)
      @reasons << Reason.new(key: key, subject: subject)
    end

    def conditions
      list = []
      list << :rate_estimated if quotes_used.any?(&:estimated?)
      list
    end

    def overall_status
      return :updating if data_status == :updating
      return :updating if nisab.status == :pending
      return :updating if account_lines.any? { |line| line.reason == :rate_pending }
      return :updating if debt_lines.any? { |line| line.status == :pending || line.quote&.pending? }

      :ready
    end

    def policy_input
      cash_total = known_cash_total if account_lines.any? && account_lines.all?(&:ok?)

      ZakatAssessment::Policy::Input.new(
        as_of: as_of,
        data_status: overall_status,
        cash_total: cash_total,
        debt_total: debt_total,
        blocking: reasons.map(&:key),
        conditions: conditions,
        nisab_amount: nisab.amount,
        nisab_estimated: nisab.estimated?,
        hawl: hawl
      )
    end

    def with_consistent_read(&block)
      if ActiveRecord::Base.connection.transaction_open?
        yield
      else
        ActiveRecord::Base.transaction(isolation: :repeatable_read, &block)
      end
    end
end
