import { Controller } from '@hotwired/stimulus';
import { showFirstRow } from '../util/first_row';

// Attributes this controller owns. The search frame re-renders by morphing, and the
// server-rendered markup has none of them, so the morph must not strip them.
const OWNED_ATTRIBUTES = new Set([
  'data-expanded',
  'data-overflowing',
  'style',
]);

/**
 * Shows only the first row of a search pill input's tags and a "show all / collapse"
 * toggle while there is more than one row. The element carries the state as
 * `data-expanded` / `data-overflowing`; the template reads them through Tailwind
 * `group-data-*` variants. On a full page load first_paint.ts has already cut the row
 * before this controller connects.
 */
export default class extends Controller<HTMLElement> {
  static targets = ['content'];

  declare readonly hasContentTarget: boolean;
  declare readonly contentTarget: HTMLElement;

  #resizeObserver?: ResizeObserver;
  #mutationObserver?: MutationObserver;

  connect(): void {
    this.element.addEventListener(
      'turbo:before-morph-attribute',
      this.#keepState,
    );
    this.#resizeObserver = new ResizeObserver(this.#refresh);
    this.#mutationObserver = new MutationObserver(this.#refresh);
    this.#observe();
  }

  disconnect(): void {
    this.element.removeEventListener(
      'turbo:before-morph-attribute',
      this.#keepState,
    );
    this.#resizeObserver?.disconnect();
    this.#mutationObserver?.disconnect();
  }

  // The tags block appears with the first tag and goes with the last one.
  contentTargetConnected(): void {
    this.#observe();
  }

  toggle(): void {
    this.element.toggleAttribute('data-expanded');
    this.#refresh();
  }

  #observe(): void {
    if (!this.#resizeObserver || !this.#mutationObserver) return;

    this.#resizeObserver.disconnect();
    this.#mutationObserver.disconnect();
    if (this.hasContentTarget) {
      this.#resizeObserver.observe(this.contentTarget);
      this.#mutationObserver.observe(this.contentTarget, {
        childList: true,
        subtree: true,
        characterData: true,
      });
    }
    this.#refresh();
  }

  #refresh = (): void => {
    if (!this.hasContentTarget) {
      this.element.removeAttribute('data-overflowing');
      return;
    }

    showFirstRow(this.element, this.contentTarget);
  };

  #keepState = (event: Event): void => {
    const { attributeName } = (event as CustomEvent).detail ?? {};
    const target = event.target as Element;
    const owned =
      target === this.element ||
      (this.hasContentTarget && target === this.contentTarget);

    if (owned && OWNED_ATTRIBUTES.has(attributeName)) event.preventDefault();
  };
}
