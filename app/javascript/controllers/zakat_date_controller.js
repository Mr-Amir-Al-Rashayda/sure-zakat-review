import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["calendar", "gregorian", "hijri", "preview"];
  static values = {
    url: String,
    messages: Object,
    dirty: Boolean,
    offsetField: String,
  };

  connect() {
    this.#showCalendar(
      this.calendarTargets.find((radio) => radio.checked).value,
    );
    if (this.dirtyValue) this.refresh();
  }

  disconnect() {
    this.#cancelConversion();
  }

  toggle({ currentTarget }) {
    const calendar = currentTarget.value;
    if (!this.dirtyValue) {
      this.#showCalendar(calendar);
      return;
    }

    // Keep submitting the visible draft until its conversion succeeds.
    this.#showCalendar(this.activeCalendar);
    this.switchTo = calendar === this.activeCalendar ? null : calendar;
    if (this.switchTo) this.#convert();
  }

  refresh() {
    this.#cancelConversion();
    this.dirtyValue = true;
    this.previewTarget.textContent = this.messagesValue.pending;
    this.timer = setTimeout(() => this.#convert(), 250);
  }

  offsetChanged({ target }) {
    if (target === this.#offsetField()) this.refresh();
  }

  guardSubmit(event) {
    if (event.target !== this.element.closest("form") || !this.switchTo) return;

    event.preventDefault();
    this.previewTarget.textContent = this.messagesValue.pending;
  }

  async #convert() {
    this.#cancelConversion();
    const hijri = this.activeCalendar === "hijri";
    const active = Array.from(
      (hijri ? this.hijriTarget : this.gregorianTarget).elements,
    );
    if (active.some((input) => !input.validity.valid)) {
      this.#conversionFailed(this.messagesValue.invalid);
      return;
    }

    const params = new URLSearchParams({ date_calendar: this.activeCalendar });
    for (const input of active) params.set(input.dataset.datePart, input.value);
    const offset = this.#offsetField();
    if (offset) params.set("offset", offset.value);

    const request = new AbortController();
    this.request = request;
    try {
      const response = await fetch(`${this.urlValue}?${params}`, {
        headers: { Accept: "application/json" },
        signal: request.signal,
      });
      if (!response.ok) throw new Error(response.status);
      const preview = await response.json();
      if (this.request !== request) return;

      if (preview.invalid) {
        this.#conversionFailed(preview.text);
        return;
      }
      if (preview.date && !preview.date_hijri_day) {
        this.#conversionFailed(this.messagesValue.out_of_range);
        return;
      }

      // Update only the other calendar. The active field retains its caret and
      // the digits the person typed.
      const alternate = hijri ? this.gregorianTarget : this.hijriTarget;
      for (const input of alternate.elements) {
        input.value = preview[input.dataset.datePart] ?? "";
      }
      this.previewTarget.textContent = preview.text ?? "";
      this.dirtyValue = false;
      if (this.switchTo) this.#showCalendar(this.switchTo);
      this.switchTo = null;
    } catch {
      if (this.request === request)
        this.#conversionFailed(this.messagesValue.unavailable);
    }
  }

  #conversionFailed(message) {
    this.previewTarget.textContent = message;
    this.switchTo = null;
  }

  #cancelConversion() {
    clearTimeout(this.timer);
    this.request?.abort();
    this.request = null;
  }

  #showCalendar(calendar) {
    this.activeCalendar = calendar;
    for (const radio of this.calendarTargets)
      radio.checked = radio.value === calendar;

    const hijri = calendar === "hijri";
    this.gregorianTarget.hidden = hijri;
    this.gregorianTarget.disabled = hijri;
    this.hijriTarget.hidden = !hijri;
    this.hijriTarget.disabled = !hijri;
  }

  #offsetField() {
    if (this.hasOffsetFieldValue) {
      return this.element
        .closest("form")
        .elements.namedItem(this.offsetFieldValue);
    }
  }
}
