module ZakatReportsHelper
  # Rules behind every result and the sources each rests on (spec §4, §22).
  ZAKAT_RULE_SOURCES = {
    "R01" => %w[S03 S05],
    "R02" => %w[S04 S06],
    "R03" => %w[S04],
    "R05" => %w[S07 S08],
    "R06" => %w[S07],
    "R15" => %w[S15 S20]
  }.freeze

  ZAKAT_SOURCE_URLS = {
    "S03" => ZakatAssessment::Nisab::PUBLICATIONS.first.url,
    "S04" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+المال+المختلط",
    "S05" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=تقدير+نصاب+زكاة+النقود",
    "S06" => "https://darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+مال+تم+العثور+عليه+لاحقًا",
    "S07" => "https://darifta.ps/press/fatawa6/fatawa6.pdf#page=65",
    "S08" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=زكاة+الأرض+المعدة+للتجارة",
    "S15" => "https://www.fatawah.net/topic-details/fatwah/189/__",
    "S20" => "https://journals.iugaza.edu.ps/index.php/IUGJSLS/article/download/8649/3652/0#page=17",
    "S21" => "https://www.darifta.ps/majles/show.php?id=473#page=1"
  }.freeze

  ZAKAT_PROVIDER_URLS = {
    ZakatAssessment::RateSource::PMA_KEY => "https://www.pma.ps/currency-exchange-rates",
    "frankfurter" => "https://frankfurter.dev"
  }.freeze

  VERDICT_TONES = {
    zakat_due: :indigo,
    estimated: :amber,
    hawl_in_progress: :gray,
    below_nisab: :green,
    updating: :gray,
    review_needed: :amber
  }.freeze

  ASSET_TYPES = %w[Property Vehicle].freeze

  # "8,000.000 JOD": the currency's own minor units and its ISO code, never a
  # symbol.
  def zakat_amount(amount, currency, negative: false, css: nil)
    return tag.span(t("zakat_reports.common.unavailable"), class: "text-secondary") if amount.nil?

    tag.span(zakat_amount_text(amount, currency, negative: negative), class: class_names("whitespace-nowrap tabular-nums", css))
  end

  def zakat_amount_text(amount, currency, negative: false)
    precision = zakat_precision(currency)
    rounded = BigDecimal(amount.to_s).round(precision, BigDecimal::ROUND_HALF_UP)
    number = number_with_precision(rounded.abs, precision: precision, delimiter: ",", separator: ".")
    sign = (negative && rounded.nonzero?) || rounded.negative? ? "−" : ""
    "#{sign}#{number} #{currency}"
  end

  def zakat_precision(currency)
    Money::Currency.new(currency).default_precision
  rescue Money::Currency::UnknownCurrencyError
    2
  end

  # "1 USD = 0.709 JOD", the direction every rate is used in.
  def zakat_rate_text(quote)
    rate = number_with_precision(quote.rate, precision: 6, strip_insignificant_zeros: true, delimiter: ",")
    unit = quote.base == ZakatAssessment::Rates::GOLD ? t("zakat_reports.details.gold_unit") : "1 #{quote.base}"
    tag.span("#{unit} = #{rate} #{ZakatAssessment::Rates::TARGET}", class: "whitespace-nowrap tabular-nums")
  end

  def zakat_percent(fraction)
    number_with_precision(fraction * 100, precision: 4, strip_insignificant_zeros: true) + "%"
  end

  def zakat_gregorian(date)
    month = t("zakat_reports.calendar.gregorian_months")[date.month - 1]
    "#{date.day} #{month} #{date.year}"
  end

  def zakat_hijri(date, offset: @assessment&.hijri_offset_days || 0)
    return "" unless ZakatAssessment::SUPPORTED_DATES.cover?(date)

    hijri = ZakatAssessment::Hijri.from_date(date, offset: offset)
    month = t("zakat_reports.calendar.hijri_months.#{hijri.month_key}")
    t("zakat_reports.calendar.hijri_format", day: hijri.day, month: month, year: hijri.year)
  end

  # Gregorian first, Hijri in parentheses, everywhere a report date is shown.
  def zakat_date(date, offset: @assessment&.hijri_offset_days || 0)
    return t("zakat_reports.common.unavailable") if date.nil?

    hijri = zakat_hijri(date, offset: offset)
    hijri.blank? ? zakat_gregorian(date) : "#{zakat_gregorian(date)} (#{hijri})"
  end

  def zakat_verdict_tone(result)
    VERDICT_TONES.fetch(result.verdict, :gray)
  end

  def zakat_asset?(account)
    account.respond_to?(:accountable_type) && ASSET_TYPES.include?(account.accountable_type)
  end

  def zakat_reason_text(reason)
    subject = reason.subject
    name = subject.respond_to?(:name) ? subject.name : nil
    t("zakat_reports.reasons.#{reason.key}", name: name, currency: (subject.respond_to?(:currency) ? subject.currency : nil),
      date: zakat_gregorian(@assessment.as_of_date), default: t("zakat_reports.reasons.fallback"))
  end

  # The button that fixes a reason, next to it: [label, path, link options].
  def zakat_reason_fix(reason)
    subject = reason.subject
    drawer = { data: { turbo_frame: "drawer", turbo_prefetch: false } }

    case reason.key
    when :ownership_unanswered, :ownership_not_for_date, :share_unanswered
      [ t("zakat_reports.fixes.set_share"), zakat_details_path(subject), drawer ]
    when :details_unanswered, :interest_amount_missing, :interest_exceeds_share
      [ t("zakat_reports.fixes.answer"), zakat_details_path(subject), drawer ]
    when :purpose_unanswered, :purpose_not_for_date
      [ t("zakat_reports.fixes.set_purpose"), zakat_details_path(subject), drawer ]
    when :missing_valuation
      [ t("zakat_reports.fixes.add_valuation"), new_valuation_path(account_id: subject.id), { data: { turbo_frame: "modal" } } ]
    when :no_balance_basis, :missing_balance, :unproven_basis
      [ t("zakat_reports.fixes.add_balance"), new_valuation_path(account_id: subject.id), { data: { turbo_frame: "modal" } } ]
    when :unreflected_activity, :foreign_currency_activity, :negative_balance
      [ t("zakat_reports.fixes.open_account"), account_path(subject), {} ]
    when :rate_unsupported, :rate_unavailable, :rate_stale
      currency = subject.respond_to?(:currency) ? subject.currency : subject
      [ t("zakat_reports.fixes.enter_rate", currency: currency), edit_zakat_report_rate_path(currency), drawer ]
    when :new_accounts, :selection_needs_review, :transfer_gap, :no_accounts
      [ t("zakat_reports.fixes.review_accounts"), "#zakat-accounts", {} ]
    when :coverage_unconfirmed
      [ t("zakat_reports.fixes.review_coverage"), "#zakat-coverage", {} ]
    when :debt_review
      [ t("zakat_reports.fixes.review_debt"), edit_zakat_report_debt_decision_path(account_id: subject.account.id, due_on: subject.due_on.iso8601), drawer ]
    when :debts_unconfirmed, :debts_changed
      [ t("zakat_reports.fixes.review_debts"), "#zakat-debts", {} ]
    when :nisab_missing
      [ t("zakat_reports.fixes.set_nisab"), edit_zakat_report_threshold_path, drawer ]
    when :balances_behind
      [ t("zakat_reports.fixes.sync"), "#zakat-sync", {} ]
    end
  end

  def zakat_details_path(account)
    zakat_asset?(account) ? edit_zakat_report_asset_path(account) : edit_zakat_report_account_path(account)
  end

  # A small button for a fix, the same everywhere it appears.
  def zakat_fix_button(reason, css: nil)
    label, path, options = zakat_reason_fix(reason)
    return nil unless label

    render DS::Link.new(text: label, href: path, variant: "outline", size: :sm, class: css, **(options || {}))
  end

  def zakat_condition_text(condition, evaluation)
    hawl = evaluation.result.hawl
    t("zakat_reports.conditions.#{condition}",
      due_date: hawl.due_date && zakat_date(hawl.due_date),
      start_date: hawl.start_date && zakat_date(hawl.start_date),
      nisab: t("zakat_reports.nisab.kinds.#{evaluation.nisab.kind || :gold_estimate}"))
  end

  # A line's last column: its JOD contribution, or one short reason.
  def zakat_line_status(line, amount)
    if line.ok?
      zakat_amount(amount, ZakatAssessment::REPORT_CURRENCY)
    else
      tag.span(t("zakat_reports.line_reasons.#{line.reason}", default: t("zakat_reports.line_reasons.fallback")), class: "text-warning")
    end
  end

  def zakat_share_label(choice)
    fraction = choice&.share_fraction
    return t("zakat_reports.accounts.share.unanswered") if fraction.nil?
    return t("zakat_reports.accounts.share.not_for_date") unless choice.ownership_applies_on?(@assessment.as_of_date)
    return t("zakat_reports.accounts.share.all_mine") if fraction >= 1
    return t("zakat_reports.accounts.share.none_mine") if fraction.zero?

    t("zakat_reports.accounts.share.partly", percent: zakat_percent(fraction))
  end

  def zakat_source_link(source_id)
    link_to t("zakat_reports.sources.#{source_id}"), ZAKAT_SOURCE_URLS.fetch(source_id),
            target: "_blank", rel: "noopener noreferrer", class: "underline text-link"
  end

  # Only http(s) links that passed validation are rendered as links.
  def zakat_external_link(title, url)
    return title if url.blank?

    link_to title, url, target: "_blank", rel: "noopener noreferrer nofollow", class: "underline text-link"
  end

  def zakat_provider_name(key)
    t("zakat_reports.providers.#{key.to_s.tr(":", "_")}", default: key.to_s)
  end

  # Where a marker sits on a 0..scale bar, as a CSS inset percentage.
  def zakat_bar_percent(value, scale)
    return 0 if value.nil? || scale.nil? || scale.zero?

    [ [ (value / scale * 100).to_f, 0 ].max, 100 ].min.round(2)
  end
end
