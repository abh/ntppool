/**
 * Simple Bootstrap loader - loads custom bundle with Alert, Dropdown, and Collapse
 *
 * This replaces the complex component detection logic with a simple,
 * maintainable approach that loads a pre-configured bundle.
 */

/** The parts of Bootstrap's Modal that client code uses. */
export interface BootstrapModal {
  show(): void;
  dispose(): void;
}

export interface BootstrapModalStatic {
  new (element: Element): BootstrapModal;
  getInstance(element: Element): BootstrapModal | null;
}

interface BootstrapPopover {
  hide(): void;
  dispose(): void;
}

interface BootstrapPopoverStatic {
  getInstance(element: Element): BootstrapPopover | null;
  getOrCreateInstance(element: Element): BootstrapPopover;
}

// Extend Window interface to include bootstrap
declare global {
  interface Window {
    bootstrap?: {
      Dropdown?: any;
      Alert?: any;
      Collapse?: any;
      Popover?: BootstrapPopoverStatic;
      Modal?: BootstrapModalStatic;
    };
  }
}

/**
 * Check if Bootstrap components are needed on the page
 */
function hasBootstrapComponents(): boolean {
  return !!(
    document.querySelector('[data-bs-toggle="dropdown"]') ||
    document.querySelector('[data-bs-toggle="collapse"]') ||
    document.querySelector('[data-bs-toggle="popover"]') ||
    document.querySelector('.alert-dismissible') ||
    document.querySelector('[data-dismiss="alert"]') ||
    document.querySelector('.dropdown-toggle') ||
    document.querySelector('.dropdown-menu') ||
    document.querySelector('.collapse')
  );
}

/**
 * Initialize Bootstrap if needed
 */
export async function initializeBootstrap(): Promise<void> {
  document.addEventListener('click', event => {
    const target = event.target;
    if (!(target instanceof Node)) return;
    document.querySelectorAll('.monitor-rtt-trigger[aria-describedby]').forEach(trigger => {
      if (!trigger.contains(target)) window.bootstrap?.Popover?.getInstance(trigger)?.hide();
    });
  });

  // Charts build their legend popovers after the chart data loads, which is
  // after the bundle's own page-load initialization. Listen for them whether
  // or not the page had other Bootstrap components at load time.
  document.addEventListener('chart-popovers-created', async (event: Event) => {
    const customEvent = event as CustomEvent;
    console.log('Chart popovers created, loading Bootstrap bundle', customEvent.detail);
    await loadBootstrapBundle();

    // After Bootstrap loads, manually initialize the specific popovers
    if (customEvent.detail && customEvent.detail.popovers) {
      initializeSpecificPopovers(customEvent.detail.popovers);
    }
  });

  if (!hasBootstrapComponents()) {
    console.log('No Bootstrap components detected, skipping load');
    return;
  }

  await loadBootstrapBundle();
}

export function disposeRTTPopovers(container: Element): void {
  container.querySelectorAll('.monitor-rtt-trigger').forEach(trigger => {
    const popover = window.bootstrap?.Popover?.getInstance(trigger);
    popover?.hide();
    popover?.dispose();
  });
}

/**
 * Load and initialize Bootstrap bundle
 */
export async function loadBootstrapBundle(): Promise<void> {
  try {
    // Load our custom bundle (includes Dropdown + Alert + Collapse + Popover)
    // @ts-ignore - This is a plain JS file with our custom Bootstrap bundle
    await import('./bootstrap-bundle.js');
    console.log('Bootstrap custom bundle loaded successfully');

    // Dispatch event for any code that needs to know Bootstrap is ready
    document.dispatchEvent(new CustomEvent('bootstrap-ready'));
  } catch (error) {
    console.error('Failed to load Bootstrap bundle:', error);

    // Dispatch error event
    document.dispatchEvent(new CustomEvent('bootstrap-error', {
      detail: { error }
    }));
  }
}

/**
 * Initialize specific popover elements after Bootstrap is loaded
 */
function initializeSpecificPopovers(elements: Element[]): void {
  try {
    // Use globally available Bootstrap.Popover
    if (typeof window !== 'undefined' && window.bootstrap && window.bootstrap.Popover) {
      elements.forEach(element => {
        if (!element.isConnected) return;
        try {
          // The bundle's page-load init may already have bound this element
          // (when it was imported after the legend was built); reuse it.
          window.bootstrap.Popover.getOrCreateInstance(element);
          console.log('Manually initialized popover for element:', element.textContent);
        } catch (error) {
          console.error('Failed to initialize individual popover:', error);
        }
      });

      console.log(`Manually initialized ${elements.length} specific popover(s)`);
    } else {
      console.error('Bootstrap.Popover not available globally');
    }
  } catch (error) {
    console.error('Failed to initialize specific popovers:', error);
  }
}
