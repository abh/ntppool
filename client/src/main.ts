/**
 * Main application entrypoint
 * Includes analytics and chart initialization for NTP Pool
 */

// Import Bootstrap CSS (SCSS will be processed by Vite)
import './styles/bootstrap.scss';


import {
  registerAllComponents,
  isWebComponentsSupported,
  CHART_TAG_NAMES
} from '@/components/index';
import { querySelector, showError, showLegacyMessage, initializeGraphExplanation } from '@/utils/dom-utils';



/**
 * Initialize Web Components for charts
 */
async function initializeWebComponents(): Promise<void> {
  const legacyContainer = querySelector('#legacy-graphs');

  if (!isWebComponentsSupported()) {
    showLegacyMessage(legacyContainer);
    return;
  }

  try {
    // Register all chart components
    await registerAllComponents();

    console.log('NTP Pool chart components initialized successfully');

    // Dispatch ready event
    document.dispatchEvent(new CustomEvent('ntp-charts-ready'));

  } catch (error) {
    console.error('Failed to initialize chart components:', error);

    // The browser is fine; a chart module failed to load
    if (legacyContainer) {
      showError(legacyContainer, 'The charts could not be loaded. Please try reloading the page.');
    }

    throw error;
  }
}

// Auto-initialize when DOM is ready if chart elements are present
function checkAndInitialize(): void {
  // Check if any chart elements are present
  const selector = CHART_TAG_NAMES.join(', ');
  if (document.querySelector(selector)) {
    initializeWebComponents().catch(error => {
      console.error('Failed to initialize charts:', error);
    });
  }

  // Initialize status page
  initializeStatusPage().catch(error => {
    console.error('Failed to initialize status page:', error);
  });

  // Initialize graph explanation functionality
  initializeGraphExplanation();

  // Initialize WebForm.dev integration
  initializeWebForm();

  // Initialize HTMX
  initializeHTMX().catch(error => {
    console.error('Failed to initialize HTMX:', error);
  });

  // Initialize Bootstrap components conditionally
  initializeBootstrap();

  // Guard forms marked data-submit-once against double submits
  initializeSubmitOnce();

  // Toggle classes from data-toggle-class/data-toggle-target attributes
  initializeToggleClass();

  // Run the staff search from data-search-query links
  initializeSearchLink();
}

// Initialize when DOM is ready
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', checkAndInitialize);
} else {
  // DOM is already ready
  checkAndInitialize();
}


// Load analytics
import './analytics';

// Load status page integration
import { initializeStatusPage } from './status-page';

// Load HTMX conditionally
import { initializeHTMX } from './htmx-loader';

// Load Bootstrap components conditionally
import { initializeBootstrap } from './bootstrap-loader';

// Load mobile navigation
import './mobile-nav';

// Load search results filter
import './search-results-filter';

// Load WebForm.dev integration
import { initializeWebForm } from './webform';

// Load submit-once form guard
import { initializeSubmitOnce } from './submit-once';

// Load data-attribute class toggle
import { initializeToggleClass } from './toggle-class';

// Load staff search links
import { initializeSearchLink } from './search-link';
