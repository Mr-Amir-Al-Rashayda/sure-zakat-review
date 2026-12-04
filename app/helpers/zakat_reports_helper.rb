module ZakatReportsHelper
  # Rule references shown with every result and the sources each one rests on
  # (spec §4, §22). Titles are translated; the links are the published pages.
  ZAKAT_RULE_SOURCES = {
    "R01" => %w[S03 S05],
    "R02" => %w[S04 S06],
    "R03" => %w[S04],
    "R15" => %w[S15 S20]
  }.freeze

  # As listed in the research reference (spec §22).
  ZAKAT_SOURCE_URLS = {
    "S03" => "https://www.darifta.ps/news/shownew.php?title=%EF%BB%BFمقادير+صدقة+الفطر،+وفدية+الصوم،+ونصاب+زكاة+المال+لهذا+العام+1447هـ%2F2026م",
    "S04" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+المال+المختلط",
    "S05" => "https://www.darifta.ps/fatawa/showfatwa.php?subfatwa=تقدير+نصاب+زكاة+النقود",
    "S06" => "https://darifta.ps/fatawa/showfatwa.php?subfatwa=حكم+زكاة+مال+تم+العثور+عليه+لاحقًا",
    "S15" => "https://www.fatawah.net/topic-details/fatwah/189/__",
    "S20" => "https://journals.iugaza.edu.ps/index.php/IUGJSLS/article/download/8649/3652/0#page=17"
  }.freeze

  VERDICT_TONES = {
    due_under_policy: :indigo,
    below_nisab: :green,
    hawl_not_elapsed: :gray,
    conditional_estimate: :amber,
    unavailable: :red
  }.freeze

  # Arabic copy reads right to left; the rest of the app has no RTL layout
  # yet, so only this page turns its direction.
  def zakat_page_direction_attributes
    I18n.locale.to_s.start_with?("ar") ? { dir: "rtl", lang: I18n.locale } : {}
  end

  def zakat_money(amount, currency)
    return t("zakat_reports.report.not_determined") if amount.nil?

    Money.new(amount, currency).format
  end

  def zakat_state_key(result)
    result.verdict == :unavailable ? :"unavailable_#{result.data_status}" : result.verdict
  end

  def zakat_state_label(result)
    t("zakat_reports.states.#{zakat_state_key(result)}.label")
  end

  def zakat_state_tone(result)
    return :amber if result.verdict == :unavailable && result.data_status == :updating

    VERDICT_TONES.fetch(result.verdict, :gray)
  end

  def zakat_reason_text(reason)
    t("zakat_reports.reasons.#{reason}")
  end

  def zakat_condition_text(condition, result)
    t("zakat_reports.conditions.#{condition}", due_date: result.hawl_due_date && l(result.hawl_due_date, format: :long))
  end

  def zakat_hawl_text(result)
    due = result.hawl_due_date && l(result.hawl_due_date, format: :long)
    t("zakat_reports.hawl_statuses.#{result.hawl_status}", due_date: due)
  end

  def zakat_reading_detail(reading, as_of)
    if !reading.ok?
      zakat_reason_text(reading.reason)
    elsif reading.carried_forward?(as_of)
      t("zakat_reports.report.accounts.carried_forward", date: l(reading.balance_date, format: :long))
    else
      t("zakat_reports.report.accounts.on_date", date: l(reading.balance_date, format: :long))
    end
  end

  def zakat_source_link(source_id)
    link_to t("zakat_reports.sources.#{source_id}"), ZAKAT_SOURCE_URLS.fetch(source_id),
            target: "_blank", rel: "noopener noreferrer", class: "underline text-link"
  end

  # Only http(s) links that passed model validation are rendered as links.
  def zakat_nisab_source(assessment)
    title = assessment.nisab_source_title
    return t("zakat_reports.report.not_determined") if title.blank?
    return title if assessment.nisab_source_url.blank?

    link_to title, assessment.nisab_source_url, target: "_blank", rel: "noopener noreferrer nofollow", class: "underline text-link"
  end

  def zakat_status_options(attribute)
    ZakatAssessment.public_send(attribute.to_s.pluralize).keys.map do |value|
      [ value, t("zakat_reports.form.options.#{attribute}.#{value}.label"), t("zakat_reports.form.options.#{attribute}.#{value}.hint") ]
    end
  end
end
