import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["list", "selected", "estimateYear"];

  rememberFocus(event) {
    if (event.detail === 0) this.focusYear = event.currentTarget.dataset.year;
  }

  selectedTargetConnected(option) {
    if (this.hasEstimateYearTarget) {
      this.estimateYearTarget.value = option.dataset.year;
    }

    const list = this.listTarget;
    const item = option.getBoundingClientRect();
    const visible = list.getBoundingClientRect();
    if (item.top < visible.top) list.scrollTop += item.top - visible.top;
    if (item.bottom > visible.bottom) {
      list.scrollTop += item.bottom - visible.bottom;
    }

    if (option.dataset.year === this.focusYear) {
      this.focusYear = null;
      if (document.activeElement === document.body) {
        option.focus({ preventScroll: true });
      }
    }
  }

  estimateYearTargetConnected(input) {
    if (this.hasSelectedTarget) input.value = this.selectedTarget.dataset.year;
  }
}
