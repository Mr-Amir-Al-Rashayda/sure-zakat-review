# A date typed in either calendar. The Gregorian field holds an ISO date;
# the Hijri one is day, month and year in the report's Hijri calendar (with
# its local correction). Either way the result is one canonical Date, which
# is all that is stored.
class ZakatAssessment::DateInput
  def initialize(params, prefix:, offset: 0)
    @params = params || {}
    @prefix = prefix.to_s
    @offset = offset
  end

  def calendar
    value(:"#{prefix}_calendar") == "hijri" ? :hijri : :gregorian
  end

  # nil when nothing was entered, :invalid when the parts are not a date.
  def date
    calendar == :hijri ? hijri_date : gregorian_date
  end

  private
    attr_reader :params, :prefix, :offset

    def value(key)
      params[key].to_s.strip.presence
    end

    def gregorian_date
      raw = value(prefix.to_sym)
      return nil if raw.nil?

      Date.iso8601(raw)
    rescue Date::Error
      :invalid
    end

    def hijri_date
      parts = %w[year month day].map { |part| value(:"#{prefix}_hijri_#{part}") }
      return nil if parts.all?(&:nil?)
      return :invalid if parts.any? { |part| part.nil? || !part.match?(/\A\d{1,4}\z/) }

      ZakatAssessment::Hijri.new(*parts.map(&:to_i)).to_date(offset: offset)
    rescue ZakatAssessment::Hijri::InvalidDate
      :invalid
    end
end
