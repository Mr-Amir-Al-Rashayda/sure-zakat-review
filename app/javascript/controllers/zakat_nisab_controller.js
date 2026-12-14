import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["result"];

  connect() {
    this.previous = this.comparison;
  }

  keepOpen(event) {
    if (event.detail.attributeName === "open") event.preventDefault();
  }

  refresh() {
    const current = this.comparison;
    if (current === this.previous) return;

    this.previous = current;
    if (!current || matchMedia("(prefers-reduced-motion: reduce)").matches)
      return;

    this.resultTarget.animate(
      [
        { boxShadow: "inset 0 0 0 2px var(--utility-border-secondary)" },
        { boxShadow: "inset 0 0 0 0 transparent" },
      ],
      { duration: 460, easing: "ease-out" },
    );
  }

  get comparison() {
    return this.hasResultTarget ? this.resultTarget.textContent.trim() : null;
  }
}
