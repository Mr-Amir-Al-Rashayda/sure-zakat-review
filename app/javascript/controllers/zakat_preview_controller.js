import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="zakat-preview"
//
// Reloads a Turbo Frame from the server while a value is typed (the share of
// an account), so the preview uses the server's own validation, rate and
// currency formatting. Nothing is saved until the form is submitted.
export default class extends Controller {
  static targets = ["input", "frame"];
  static values = { url: String, param: String };

  disconnect() {
    clearTimeout(this.timer);
  }

  refresh() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      const params = new URLSearchParams({
        [this.paramValue]: this.inputTarget.value,
      });
      this.frameTarget.src = `${this.urlValue}?${params}`;
    }, 250);
  }
}
