// Room under the first row for the bottom padding and border of an AND/OR group box.
const ROW_PADDING_PX = 5;

/**
 * Cuts the tags of a search pill input to their first row unless the bar carries
 * `data-expanded`, and marks it `data-overflowing` while there is more than one row.
 * Rows are measured on the pills themselves — tags, op toggles and parentheses — looking
 * through the AND/OR group boxes (`data-tags-group`), which span several rows.
 *
 * Shared by the collapsible-tags controller and first_paint.ts: the same measurement on both
 * sides is what keeps the page still when the controller takes over.
 */
export function showFirstRow(bar: HTMLElement, content: HTMLElement): void {
  const height = firstRowHeight(content);
  const collapsed = height !== null && !bar.hasAttribute('data-expanded');

  content.style.maxHeight = collapsed ? `${height}px` : '';
  content.style.overflow = collapsed ? 'hidden' : '';
  bar.toggleAttribute('data-overflowing', height !== null);
}

// Height that shows the first row whole and nothing of the second; null when there
// is only one row.
function firstRowHeight(content: HTMLElement): number | null {
  const rects = Array.from(
    content.querySelectorAll<HTMLElement>(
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
  const top = content.getBoundingClientRect().top;

  // A little below the row, for the group boxes' padding and border, but above the next row.
  return Math.ceil(
    Math.min(firstRowBottom + ROW_PADDING_PX, secondRowTop) - top,
  );
}
