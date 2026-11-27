# CLAUDE.md - Client Directory

This file provides guidance to AI coding assistants when working with the NTP Pool Project's frontend TypeScript/Vite build system.

## Overview

The `client/` directory contains the modern TypeScript frontend build system for the NTP Pool Project. It uses Vite as the build tool, TypeScript for type safety, SCSS for styling, and integrates with the Perl backend via HTMX and API calls.

## Technology Stack

- **Build Tool**: Vite (development server and production builds)
- **Language**: TypeScript (ES2022 target with strict mode)
- **Styling**: SCSS (Bootstrap 5 + custom components)
- **Charts**: D3.js v7 with TypeScript integration
- **Frontend Framework**: HTMX for dynamic interactions
- **Web Components**: Custom elements for reusable chart components
- **Package Manager**: npm

## Critical: Content Security Policy (CSP) Compliance

**ABSOLUTE RULE - NO EXCEPTIONS:**
- **NEVER create inline styles** (e.g., `style="background-color: red;"` or `element.style.backgroundColor = 'red'`)
- **NEVER create inline JavaScript** (e.g., `onclick="doSomething()"` or inline `<script>` tags)
- **NEVER use `document.createElement('style')` or dynamic style injection**
- **ALL CSS must be in external .scss files in `src/styles/`**
- **ALL JavaScript must be in external .ts/.js files in `src/`**

CSP policies WILL block any inline styles or scripts, causing features to break silently. This rule is non-negotiable for security and functionality.

## Directory Structure

```
client/
├── src/
│   ├── styles/           # SCSS stylesheets
│   │   ├── _components.scss    # All custom component styles
│   │   ├── _variables.scss     # CSS custom properties & SCSS vars
│   │   ├── _fonts.scss         # Font definitions
│   │   └── bootstrap.scss      # Bootstrap imports & config
│   ├── components/       # Web Components (charts, interactive elements)
│   │   ├── base-chart.ts       # Base chart component class
│   │   ├── server-chart.ts     # Server offset/score charts
│   │   └── zone-chart.ts       # Zone server count charts
│   ├── charts/           # D3.js chart implementations
│   ├── types/            # TypeScript type definitions
│   │   ├── api.ts              # API response types
│   │   └── charts.ts           # Chart component types
│   ├── utils/            # Shared utility functions
│   ├── htmx-features.ts  # HTMX integration logic
│   ├── htmx-loader.ts    # HTMX initialization
│   ├── bootstrap-loader.ts # Bootstrap JS initialization
│   └── main.ts           # Main entry point
├── package.json          # Dependencies and scripts
├── tsconfig.json         # TypeScript configuration
├── vite.config.ts        # Development build config
├── vite.config.production.ts # Production build config
└── README.md             # Detailed technical documentation
```

## Development Commands

### From Client Directory
```bash
cd client

# Install dependencies
npm install

# Type checking
npm run type-check
npm run lint

# Development server with hot reload
npm run dev

# Build for development (with source maps)
npm run build:dev

# Build for production (minified, optimized)
npm run build

# Watch mode for production builds
npm run watch

# Clean build artifacts
npm run clean
```

### From Project Root
```bash
# Install dependencies
make js-deps

# Type check
make js-type-check

# Build for production
make js-build

# Development server
make js-dev

# Clean build artifacts
make js-clean
```

## TypeScript Configuration

### Strict Mode Requirements
The project uses TypeScript in strict mode with additional strictness flags:
- `strict: true` - Enable all strict type checking options
- `noUnusedLocals: true` - Error on unused local variables
- `noUnusedParameters: true` - Error on unused parameters
- `exactOptionalPropertyTypes: true` - Strict optional property handling
- `noUncheckedIndexedAccess: true` - Require index access checks

### Path Mapping
```typescript
"paths": {
  "@/*": ["src/*"],
  "@/charts/*": ["src/charts/*"],
  "@/utils/*": ["src/utils/*"],
  "@/types/*": ["src/types/*"]
}
```

Use path mappings for clean imports:
```typescript
import { ServerChartComponent } from '@/components/server-chart';
import { ChartOptions } from '@/types/charts';
```

## CSS and SCSS Architecture

### File Organization
- **`_components.scss`**: All custom component styles
- **`_variables.scss`**: CSS custom properties and SCSS variables
- **`_fonts.scss`**: Font face definitions and typography
- **`bootstrap.scss`**: Bootstrap imports and configuration

### Styling Rules
1. **External SCSS only**: Never embed CSS in TypeScript files
2. **Bootstrap utilities first**: Use Bootstrap classes where possible (`d-none`, `d-block`, `text-center`)
3. **Component grouping**: Group related styles with clear section comments
4. **Flat selectors**: Avoid deep SCSS nesting for maintainability

### Example Component Styling
```scss
// Chart components
.server-chart-container {
  position: relative;
  min-height: 400px;

  .chart-tooltip {
    position: absolute;
    background: var(--bs-body-bg);
    border: 1px solid var(--bs-border-color);
    border-radius: var(--bs-border-radius);
    padding: 0.5rem;
    pointer-events: none;
    z-index: 1000;
  }
}
```

## Component Architecture

### Web Components Pattern
Components inherit styles from page CSS (not Shadow DOM):
```typescript
class ServerChartComponent extends HTMLElement {
  constructor() {
    super();
    // Use inherit-styles="true" for Web Components
    this.setAttribute('inherit-styles', 'true');
  }
}
```

### Chart Components
- **BaseChartComponent**: Abstract base class for all charts
- **ServerChartComponent**: Server offset and score visualizations
- **ZoneChartComponent**: Zone server count trends

### API Integration
```typescript
// Type-safe API calls
const result = await fetchChartData<ServerScoreHistoryResponse>(url);
if (result.success && result.data) {
  createServerChart(container, result.data, options);
}
```

## HTMX Integration Patterns

### Dynamic Content Updates
```html
<!-- Use Bootstrap classes for show/hide behavior -->
<div hx-target="#results" hx-swap="innerHTML" class="d-none">
  <div class="alert alert-success">Update successful</div>
</div>
```

### Error Handling
```typescript
// Add comprehensive debugging to JavaScript error handlers
document.body.addEventListener('htmx:responseError', (event) => {
  console.error('HTMX Response Error:', event.detail);
  // Show user-friendly error message
});
```

### Success Indicators
Use compact success indicators (badges) instead of large alerts:
```html
<span class="badge badge-success">✓ Updated</span>
```

## Build Configuration

### Development (`vite.config.ts`)
- ES2022 target
- Source maps enabled
- Console logs preserved
- Hot module replacement
- Output: `../docs/shared/static/build/`

### Production (`vite.config.production.ts`)
- Optimized builds
- Console logs removed
- Legacy browser support
- Chunk splitting for optimal caching
- Assets inline limit: 3072 bytes (CSP requirement)

### Build Outputs
- `app.v[hash].js` - Main application bundle
- `app.v[hash]-legacy.js` - Legacy browser support
- `d3-vendor.v[hash].js` - D3.js library chunk
- Source maps for debugging

## Common Anti-Patterns to Avoid

❌ **Never Do**:
- Inline styles: `style="background-color: red;"`
- Inline JavaScript: `onclick="doSomething()"`
- CSS-in-JS: Embedding CSS template literals in TypeScript
- Complex design patterns for simple tasks
- Shadow DOM by default (use `inherit-styles="true"`)
- `<span>&times;</span>` for close buttons

✅ **Prefer**:
- External SCSS files for all styling
- External event handlers and TypeScript files
- Simple functions over complex class hierarchies
- Bootstrap utility classes
- Inherited styles for Web Components

## API Types and Integration

### Type Safety
All API responses are fully typed:
```typescript
interface ServerScoreHistoryResponse {
  server: string;
  data: Array<{
    timestamp: number;
    offset: number;
    score: number;
  }>;
}
```

### API Endpoints
- **Server Scores**: `/api/server/scores/{server}/json`
- **Zone Counts**: `/api/zone/counts/{zone_name}`

## Testing and Debugging

### TypeScript Checking
```bash
npm run type-check  # Verify types without emitting files
npm run lint       # Same as type-check (alias)
```

### Debugging
- Use `console.log` for client-side debugging (removed in production)
- Browser DevTools for runtime debugging
- Source maps available for development builds
- Vite HMR for live reloading during development

### Playwright Testing
Use Playwright to verify site behavior and layout:
```typescript
// Example test pattern
await page.goto('https://web.askdev.grundclock.com/');
await page.screenshot({ path: 'test-result.png' });
```

## Browser Support

### Modern Bundle (ES2022)
- Chrome >= 87 (2020)
- Firefox >= 78 (2020)
- Safari >= 14 (2020)
- Edge >= 88 (2021)

### Legacy Bundle (Polyfilled)
- Chrome >= 63
- Firefox >= 67
- Safari >= 12
- Edge >= 79

## Integration with Perl Backend

### Template Integration
```html
<!-- Static module loading (recommended) -->
[% page.js.push("module:app.v[hash].js") %]

<!-- Bootstrap CSS -->
[% page.css.push("app.v[hash].css") %]
```

### Cache Busting
For development testing, use cache busting parameters:
```
https://web.askdev.grundclock.com/scores/216.239.35.4?x=12345
```

## Refactoring Guidelines

When refactoring frontend code:
1. **Start minimal** - make the smallest change that achieves the goal
2. **Preserve working structure** - don't rewrite code that already works
3. **Measure success by code reduction** - fewer lines is usually better
4. **Avoid architectural complexity** - simple functions over design patterns
5. **CSP compliance first** - move CSS to external files before other changes

## Performance Considerations

### Build Optimization
- Code splitting: D3.js separated into vendor chunk
- Tree shaking: Unused code automatically removed
- Asset optimization: Images and fonts optimized
- Cache busting: Hash-based file naming for optimal caching

### Runtime Performance
- TypeScript compilation overhead: ~1-2 seconds
- Bundle size: Identical to JavaScript (types are erased)
- Runtime performance: No overhead compared to plain JavaScript
- The benefits of type safety far outweigh compilation costs

## Error Handling Best Practices

### Frontend Error Handling
```typescript
try {
  const data = await fetchAPI(url);
  processData(data);
} catch (error) {
  console.error('API Error:', error);
  showUserFriendlyError('Unable to load data. Please try again.');
}
```

### HTMX Error Integration
```typescript
document.body.addEventListener('htmx:responseError', (event) => {
  const { xhr, target } = event.detail;
  console.error('HTMX Error:', xhr.status, xhr.responseText);

  // Show error to user
  const errorDiv = document.createElement('div');
  errorDiv.className = 'alert alert-danger';
  errorDiv.textContent = 'Request failed. Please try again.';
  target.appendChild(errorDiv);
});
```

This guide ensures AI assistants understand the client-side build system and follow the project's architectural patterns and security requirements.
