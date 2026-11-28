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

// Extend Window interface to include bootstrap
declare global {
  interface Window {
    bootstrap?: {
      Dropdown?: any;
      Alert?: any;
      Collapse?: any;
      Popover?: any;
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
  // Charts build their legend popovers after the chart data loads, which is
  // after the bundle's own page-load initialization. Listen for them whether
  // or not the page had other Bootstrap components at load time.
  document.addEventListener('chart-popovers-created', async (event: Event) => {
    const customEvent = event as CustomEvent;
    console.log('Chart popovers created, loading Bootstrap bundle', customEvent.detail);
    await loadBootstrapBundle();

    // After Bootstrap loads, manually initialize the specific popovers
    if (customEvent.detail && customEvent.detail.popovers) {
      await initializeSpecificPopovers(customEvent.detail.popovers);
    }
  });

  if (!hasBootstrapComponents()) {
    console.log('No Bootstrap components detected, skipping load');
    return;
  }

  await loadBootstrapBundle();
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
async function initializeSpecificPopovers(elements: Element[]): Promise<void> {
  // Wait a bit to ensure Bootstrap is fully initialized
  await new Promise(resolve => setTimeout(resolve, 100));

  try {
    // Use globally available Bootstrap.Popover
    if (typeof window !== 'undefined' && window.bootstrap && window.bootstrap.Popover) {
      elements.forEach(element => {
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
