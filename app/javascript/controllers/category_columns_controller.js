import { Controller } from "@hotwired/stimulus";

// Fulas Bank: the two-column category picker of the Categorizar screen. The
// main categories are on the left; tapping one with subcategories shows them
// on the right. While the user types a search, the main-category toggles step
// aside and every panel opens, so any matching category can be found.
export default class extends Controller {
  static targets = ["list", "main", "panel", "hint"];
  static values = { selected: String };

  select(event) {
    this.selectedValue = event.currentTarget.dataset.categoryId;
  }

  // input->category-columns#search on the picker's search box.
  search(event) {
    this.searching = event.target.value.trim().length > 0;
    this.#render();
  }

  selectedValueChanged() {
    this.#render();
  }

  #render() {
    const searching = this.searching === true;

    this.listTarget.dataset.searching = searching;
    this.mainTargets.forEach((main) => {
      main.hidden = searching;
      main.setAttribute(
        "aria-pressed",
        main.dataset.categoryId === this.selectedValue,
      );
    });
    this.panelTargets.forEach((panel) => {
      panel.hidden =
        !searching && panel.dataset.categoryId !== this.selectedValue;
    });
    if (this.hasHintTarget) {
      this.hintTarget.hidden = searching || this.selectedValue !== "";
    }
  }
}
