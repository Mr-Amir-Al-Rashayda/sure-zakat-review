import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="zakat-date"
//
// A date field in the Gregorian or the Hijri calendar. Shows the inputs for
// the chosen calendar and asks the server for the same date in both
// calendars, so the preview uses the conversion that will be saved.
export default class extends Controller {
  static targets = [
    "calendar",
    "gregorian",
    "hijri",
    "gregorianInput",
    "hijriDay",
    "hijriMonth",
    "hijriYear",
    "preview",
  ];
  static values = { url: String };

  connect() {
    this.toggle();
  }

  disconnect() {
    clearTimeout(this.timer);
  }

  toggle() {
    const hijri = this.#calendar() === "hijri";
    this.gregorianTarget.classList.toggle("hidden", hijri);
    this.hijriTarget.classList.toggle("hidden", !hijri);
    this.refresh();
  }

  refresh() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      const params = new URLSearchParams({
        frame: this.previewTarget.id,
        date_calendar: this.#calendar(),
        date: this.gregorianInputTarget.value,
        date_hijri_day: this.hijriDayTarget.value,
        date_hijri_month: this.hijriMonthTarget.value,
        date_hijri_year: this.hijriYearTarget.value,
      });
      this.previewTarget.src = `${this.urlValue}?${params}`;
    }, 250);
  }

  #calendar() {
    return (
      this.calendarTargets.find((radio) => radio.checked)?.value || "gregorian"
    );
  }
}
