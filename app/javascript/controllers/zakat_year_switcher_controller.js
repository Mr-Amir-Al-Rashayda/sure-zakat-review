import { Controller } from "@hotwired/stimulus";

// Keeps the chosen Hawl year in view in the list of years: on a phone the
// list is a row that scrolls sideways and is redrawn on every switch, so the
// chosen year is brought back into view without moving the page.
export default class extends Controller {
  connect() {
    const current = this.element.querySelector("[aria-current='true']");
    if (!current) return;

    const list = current.closest("ul");
    if (!list || list.scrollWidth <= list.clientWidth) return;

    const offset =
      current.getBoundingClientRect().left - list.getBoundingClientRect().left;
    list.scrollLeft += offset - 4;
  }
}
