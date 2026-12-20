function initializeMobileNavigation(): void {
  const toggle = document.querySelector<HTMLButtonElement>('.mobile-nav-toggle');
  const close = document.querySelector<HTMLButtonElement>('.mobile-nav-close');
  const overlay = document.getElementById('mobile-nav');
  if (!toggle || !close || !overlay) return;

  const toggleButton = toggle;
  const closeButton = close;
  const drawerOverlay = overlay;
  const desktop = window.matchMedia('(min-width: 768px)');
  const background = document.querySelectorAll<HTMLElement>('#hd, #mainbar, #sidebar, footer');
  let open = false;
  toggleButton.hidden = false;

  function setOpen(next: boolean, restoreFocus = true): void {
    open = next;
    toggleButton.setAttribute('aria-expanded', String(open));
    drawerOverlay.classList.toggle('active', open);
    document.body.classList.toggle('mobile-nav-open', open);
    background.forEach(element => { element.inert = open; });

    if (open) {
      closeButton.focus();
    } else if (restoreFocus) {
      const target = desktop.matches ? document.querySelector<HTMLElement>('#sidebar h1 a') : toggleButton;
      target?.focus({ preventScroll: true });
    }
  }

  toggleButton.addEventListener('click', () => setOpen(!open));
  closeButton.addEventListener('click', () => setOpen(false));

  drawerOverlay.addEventListener('click', event => {
    if (event.target === drawerOverlay) setOpen(false);

    const link = (event.target as Element).closest<HTMLAnchorElement>('a[href]');
    if (link?.hash && link.origin === location.origin &&
        link.pathname === location.pathname && link.search === location.search) {
      setOpen(false, false);
    }
  });

  document.addEventListener('keydown', event => {
    if (!open || event.defaultPrevented) return;

    if (event.key === 'Escape') {
      event.preventDefault();
      setOpen(false);
    }

    if (event.key === 'Tab') {
      const focusable = Array.from(drawerOverlay.querySelectorAll<HTMLElement>(
        'a[href], button:not(:disabled), summary, input:not([type="hidden"]):not(:disabled)'
      )).filter(element => element.getClientRects().length > 0 &&
        (element.matches('summary') || !element.closest('details:not([open])')));
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      const active = document.activeElement;
      const backwards = event.shiftKey;
      if (active === (backwards ? first : last) || !drawerOverlay.contains(active)) {
        event.preventDefault();
        (backwards ? last : first)?.focus();
      }
    }
  });

  window.addEventListener('resize', () => {
    if (desktop.matches && open) setOpen(false);
  });
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initializeMobileNavigation);
} else {
  initializeMobileNavigation();
}
