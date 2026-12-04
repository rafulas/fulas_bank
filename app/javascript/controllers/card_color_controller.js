import { Controller } from "@hotwired/stimulus";

// Fulas Bank: a card's colour in its form: tapping one of the palette writes
// it into the hexadecimal field, which can also be typed into.
export default class extends Controller {
  static targets = ["input"];

  pick(event) {
    this.inputTarget.value = event.params.color;
  }
}
