import { Controller } from '@hotwired/stimulus';

// Attributes this controller owns. The search frame re-renders by morphing, and the
// server-rendered markup has none of them, so the morph must not strip them.
const OWNED_ATTRIBUTES = new Set([
  'data-expanded',
  'data-overflowing',
  'style',
]);

// Room under the first row for the bottom padding and border of an AND/OR group box.
const ROW_PADDING_PX = 5;

/**
 * Shows only the first row of a search pill input's tags and a "show all / collapse"
 * toggle while there is more than one row. The element carries the state as
 * `data-expanded` / `data-overflowing`; the template reads them through Tailwind
 * `group-data-*` variants. Rows are measured on the pills themselves — tags, op
 * toggles and parentheses — looking through the AND/OR group boxes
 * (`data-tags-group`), which span several rows.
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

    const content = this.contentTarget;
    const firstRowHeight = this.#firstRowHeight();
    const collapsed =
      firstRowHeight !== null && !this.element.hasAttribute('data-expanded');

    content.style.maxHeight = collapsed ? `${firstRowHeight}px` : '';
    content.style.overflow = collapsed ? 'hidden' : '';
    this.element.toggleAttribute('data-overflowing', firstRowHeight !== null);
  };

  // Height that shows the first row whole and nothing of the second; null when there
  // is only one row.
  #firstRowHeight(): number | null {
    const rects = Array.from(
      this.contentTarget.querySelectorAll<HTMLElement>(
        ':scope > :not([data-tags-group]), [data-tags-group] > :not([data-tags-group])',
      ),
    )
      .map((pill) => pill.getBoundingClientRect())
      .filter((rect) => rect.height > 0);
    if (rects.length === 0) return null;

    const firstRowEnd = Math.min(...rects.map((rect) => rect.bottom));
    const secondRow = rects.filter((rect) => rect.top >= firstRowEnd);
    if (secondRow.length === 0) return null;

    const firstRowBottom = Math.max(
      ...rects
        .filter((rect) => rect.top < firstRowEnd)
        .map((rect) => rect.bottom),
    );
    const secondRowTop = Math.min(...secondRow.map((rect) => rect.top));
    const top = this.contentTarget.getBoundingClientRect().top;

    // A little below the row, for the group boxes' padding and border, but above the next row.
    return Math.ceil(
      Math.min(firstRowBottom + ROW_PADDING_PX, secondRowTop) - top,
    );
  }

  #keepState = (event: Event): void => {
    const { attributeName } = (event as CustomEvent).detail ?? {};
    const target = event.target as Element;
    const owned =
      target === this.element ||
      (this.hasContentTarget && target === this.contentTarget);

    if (owned && OWNED_ATTRIBUTES.has(attributeName)) event.preventDefault();
  };
}
