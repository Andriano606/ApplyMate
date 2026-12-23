// A tiny blocking script in <head>: what must be right the first time the page is painted.
// application.js is a deferred module of over a megabyte, so whatever only it lays out is
// painted wrong first and then jumps. Keep this file free of libraries.
import { showFirstRow } from './util/first_row';

// A long search filter is hundreds of tags, cut to one row by the collapsible-tags controller.
// Until that controller exists, cut each bar while the parser is still adding it: mutation
// callbacks run before the browser paints what was added.
const parsed = new WeakSet<Element>();

const observer = new MutationObserver(() => {
  document
    .querySelectorAll<HTMLElement>('[data-controller~="collapsible-tags"]')
    .forEach((bar) => {
      if (parsed.has(bar)) return;

      const content = bar.querySelector<HTMLElement>(
        '[data-collapsible-tags-target="content"]',
      );
      if (content) showFirstRow(bar, content);
      // The input follows the tags, so once it is there they are complete
      if (content?.nextSibling) parsed.add(bar);
    });
});

observer.observe(document.documentElement, { childList: true, subtree: true });
document.addEventListener('DOMContentLoaded', () => observer.disconnect());
