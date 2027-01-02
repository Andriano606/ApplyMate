import { Controller } from '@hotwired/stimulus';

/**
 * Shows the button once the reader is two screens down, or halfway down a page too short for
 * that; a page that scrolls by less than half a screen never shows it. The state is the
 * element's `data-shown`, which the template reads through Tailwind `data-shown:` variants.
 */
export default class ScrollToTopController extends Controller<HTMLElement> {
  #pageResize?: ResizeObserver;

  connect(): void {
    window.addEventListener('scroll', this.#refresh, { passive: true });
    window.addEventListener('resize', this.#refresh);
    this.element.addEventListener(
      'turbo:before-morph-attribute',
      this.#keepState,
    );
    // A new list can change the height of the page without a scroll
    this.#pageResize = new ResizeObserver(this.#refresh);
    this.#pageResize.observe(document.documentElement);
    this.#refresh();
  }

  disconnect(): void {
    window.removeEventListener('scroll', this.#refresh);
    window.removeEventListener('resize', this.#refresh);
    this.element.removeEventListener(
      'turbo:before-morph-attribute',
      this.#keepState,
    );
    this.#pageResize?.disconnect();
  }

  scroll(): void {
    const reduced = window.matchMedia(
      '(prefers-reduced-motion: reduce)',
    ).matches;
    window.scrollTo({ top: 0, behavior: reduced ? 'instant' : 'smooth' });
  }

  #refresh = (): void => {
    const screen = window.innerHeight;
    const scrollable = document.documentElement.scrollHeight - screen;
    const threshold = Math.min(screen * 2, scrollable / 2);

    this.element.toggleAttribute(
      'data-shown',
      scrollable >= screen / 2 && window.scrollY >= threshold,
    );
  };

  // The server-rendered markup has no data-shown, so a morph of the search frame would strip it
  #keepState = (event: Event): void => {
    const { attributeName } = (event as CustomEvent).detail ?? {};
    if (event.target === this.element && attributeName === 'data-shown') {
      event.preventDefault();
    }
  };
}
