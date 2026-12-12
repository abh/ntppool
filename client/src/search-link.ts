/**
 * data-search-query="<query>": a click puts the query in the staff search
 * box (#search_form's q field) and submits the form, so the box, the filters
 * and the results stay in sync. Delegated on document so links in
 * htmx-swapped search results work too.
 */

export function initializeSearchLink(): void {
  document.addEventListener('click', event => {
    if (!(event.target instanceof Element)) {
      return;
    }
    const link = event.target.closest<HTMLElement>('[data-search-query]');
    if (!link) {
      return;
    }
    event.preventDefault();

    const query = link.dataset['searchQuery'];
    const form = document.getElementById('search_form');
    const field = form instanceof HTMLFormElement ? form.elements.namedItem('q') : null;
    if (!query || !(form instanceof HTMLFormElement) || !(field instanceof HTMLInputElement)) {
      console.error('data-search-query needs a query and a #search_form with a q field', link);
      return;
    }

    field.value = query;
    form.requestSubmit();
  });
}
