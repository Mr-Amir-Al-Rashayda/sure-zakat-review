import { Controller } from "@hotwired/stimulus";

// Connects to data-controller="zakat-form"
//
// Shows a field group only while the radio answer it depends on is chosen
// (the debt amount for "I confirm an amount", the new Hawl dates for "it was
// all used up"). The server renders the same initial state, and clears values
// that do not apply on save, so the form still works without JavaScript.
export default class extends Controller {
  static targets = ["conditional"];

  connect() {
    this.refresh();
  }

  refresh() {
    this.conditionalTargets.forEach((element) => {
      const checked = this.element.querySelector(
        `input[type="radio"][name="${element.dataset.showFor}"]:checked`,
      );
      // show-value may list several answers, separated by spaces.
      const values = (element.dataset.showValue || "").split(" ");
      element.classList.toggle("hidden", !values.includes(checked?.value));
    });
  }
}
