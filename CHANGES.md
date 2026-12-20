# Changelog

All notable changes to the NTP Pool Project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## prod-2026.12.4

### Website

- The public site now works on phones. Pages fit the screen, and a menu
  button opens the navigation and translations. It works from the
  keyboard, and the links are still there with JavaScript off.
- On phones, the homepage has "Use the pool" and "Join the pool" buttons
  above the list of active servers.
- Zone and score graphs fit the width of the screen. Wide configuration
  examples and the DNS status table scroll on their own.
- On touch screens, tap a monitor name in the score graph legend to see
  its round-trip time when the legend has no RTT column for it.
- The "Use" and "Join" links at the top of each page are now translated.

### Accounts and servers

- Fix: server score pages no longer show the account ID next to the
  account name. On the management site, the account ID appears in the
  page footer next to the server ID (thanks Jeff Geerling).
- Fix: account owners can now clear the page URL when turning off their
  public profile, instead of the empty value being ignored. The account
  form notes that a public profile requires a page URL.
- Fix: unnamed accounts now show a fallback label (organization name or
  account ID) instead of a blank name in the sidebar, team page,
  move-servers picker, invitations, delete confirmation, and invoice
  pages.

## prod-2026.12.3

### Server score pages

- Score logs can be downloaded as JSON as well as CSV. The download
  links sit between the graph and the monitor table, with help on
  reading the graph and changing the log query.
- The graph keeps both axes visible on narrow screens, and the monitor
  table scrolls on its own.
- Fix: one far-off reading from a monitor that doesn't count toward the
  score no longer stretches the offset axis. Points outside the axis are
  drawn at its edge, and a button shows all offsets (thanks theking2).

### Accounts and servers

- The network number (ASN) is now shown only to staff, as "AS64496"
  with the network name on hover. Server owners no longer see it on
  their server and monitor pages.

## prod-2026.12.2

### Accounts and servers

- Server and monitor owners can see the network number (ASN) and
  organization for each address when available. These details stay off
  public profiles and score pages.
- “Manage account” stays visible when the account switcher is closed.
  The sidebar groups staff tools separately.

### 🧙🏼‍♀️ Admin features

- Vendor admins can search vendor zones by account and see which accounts
  need attention. Each pending zone shows whether the plan covers it and
  whether the first invoice is still unpaid.
- Click an ASN in staff search results to find other servers and monitors
  on that network. The search keeps your “Include deleted” setting.

### Website

- Fix: malformed form submissions from signed-in users now return HTTP 400.
  A page error no longer takes the site down for other users.
- Fix: template errors no longer log query strings that can contain sign-in codes.

## prod-2026.12.1

### Upgrade notes

- Before enforcing bearer tokens on stripe-gw, set `stripe_gw_token_file`
  on the website so billing requests carry its projected token. The
  website picks up token rotation without a restart.

### Accounts and servers

- Fix: invitation links in account emails open the invitation page again.
  Account creation and invitation lookup failures now explain what happened.
- Fix: the server page and public profile show when a server is being
  removed or has left the Pool.
- Fix: score graphs load on public profiles viewed from the management
  site with JavaScript off.
- Fix: when the audit log can't load, it says it's unavailable. Team
  changes made with read-only access now return an access error.

### 🖥️ Monitor Management

- Each IP address on the monitor pages has a connection symbol (✔
  connected, ▲ not seen recently, ✖ gone, ○ paused, pending or unknown).
  Hover over it for the status and last-seen time when available. If IPv4
  and IPv6 have different statuses, the badges in the card header or
  admin list label each one by address family.
- Fix: monitor deletion and monitor settings links keep the selected
  account when you manage more than one.

### 🛒 Vendors

- Fix: vendor plans and checkout prices account for the zones already
  approved on the account. Buying for an approved zone counts its
  devices and zone only once.
- Fix: checkout returns explain when a payment is still pending and let
  the vendor check again or restart an expired checkout.
- Fix: after a successful Stripe payment, the checkout page offers a
  retry link if it couldn't record the subscription. If it recorded the
  payment but couldn't confirm which zone to submit, the zone page lets
  the vendor finish the submission.

### 🧙🏼‍♀️ Admin features

- Staff in any role can use admin search. Search results for monitors
  without an account no longer link to the staff member's own account.
- Fix: approving or rejecting a vendor zone or adding it to an agreement
  requires submitting the form. Opening a link can no longer change the
  zone. These actions also work from older links that use a numeric zone ID.
- Fix: staff with read-only access to an account's servers no longer see
  edit controls, a “Move servers” link or a prompt to verify servers.
- Fix: monitor and vendor admins can now find “Connected apps” in the
  sidebar to review and revoke their grants.

## prod-2026.12.0

### 🖥️ Monitor Management

- A monitor with both an IPv4 and an IPv6 address can have one of them
  deleted from its page ("Delete IPv4 or IPv6 only"). The monitor keeps
  running on the other address
- The monitor page marks an address "Paused by local clock check" when
  the monitor reports that its local clock check is holding back
  polling
- Fix: a monitor can add its second address (IPv4 or IPv6) by
  registering again. Accepting the registration failed with "odd number
  of arguments", and the confirm page showed an empty location list. The
  page now says the address is added to the existing monitor, which
  keeps its name and location

### 🌐 User Interface & Experience

- Fix: after saving the account settings, the form stays editable, so
  another change doesn't need a page reload
- Fix: moving servers to another account no longer drops a selected
  server that left the account after the form was shown; the form shows
  an error and the current server list instead. Submitting without any
  selected servers shows an error, and the done page lists the servers
  that moved
- Fix: a visitor who sends too many requests gets a "Too Many Requests"
  page asking them to wait and try again, and the page isn't cached
- Fix: on the management site's score pages, the account name links to
  the account's public profile when it's enabled, and account members
  get a "Manage account" link
- Fix: with JavaScript off, the public profile page shows each server's
  score graph
- Fix: the public profile page no longer shows an empty "Server
  traffic/load stats and graphs" line for servers without stats links
- Fix: the account data download page no longer shows an empty list and
  the "Archives will be available" note before any download was requested

### 🧙🏼‍♀️ Admin features

- Staff can move servers to any account by entering its account ID on
  the move page. Before, the page only offered accounts that share a
  user with the current one, often none
- The vendor invoice form shows each plan's price and marks the plans
  the account is over the limits for. The standard and negotiated terms
  each say what they cover, and the zones and quantity for negotiated
  terms are under that option
- The staff search has a "Search syntax" list of what a query can match,
  including CIDR blocks (/16 or longer for IPv4, /32 or longer for IPv6),
  `zone:` and `monitors:`. A query the API can't search, like a CIDR
  block that's too wide, shows why instead of "Search temporarily
  unavailable"
- The staff search lists matching servers and monitors that have no
  account under "(no account)"
- When the netspeed a server is published with is below the one set
  for it, the server page shows staff both and what holds it back, like
  "1.2 Gbit (target 3 Gbit, limited by prefix budget)"
- The staff search shows a server's netspeed like the server page does,
  "1.5 Gbit" instead of the rounded "2G"
- Fix: vendor and monitor admins, who can see an account's servers but
  not change them, get "access denied" on the move page instead of a
  form that fails when submitted

## prod-2026.11.5

### 🌐 User Interface & Experience

- The server score page and the public profile page say when a server
  is out of the pool because its score is too low
- A deleted server's score page hides its history after 30 days
  (previously 6 months), when the history graphs stop having data
- Fix: the public profile page marks a server with a zero netspeed as
  "monitoring only"

## prod-2026.11.4

### 🌐 User Interface & Experience

- The server chart legend lists monitors held in reserve for the server
  under "Reserve", after the candidate monitors and before pending ones
- The "Client distribution" section on the server page is hidden when
  there is no DNS answer data for the server
- Fix: the RTT details in the server chart legend open on the
  management site's server pages

## prod-2026.11.3

### 🌐 User Interface & Experience

- The "Client distribution" text on the server page explains which DNS
  answers each zone counts, with an example from one of the server's own
  zones
- Fix: "New account" opens the new account with its settings form ready
  to edit, instead of a disabled form with the sidebar still on the
  previous account

### 🖥️ Monitor Management

- Monitor cards are more compact: the name, badges, addresses, client
  version and tests per minute fit in a few lines. A status that differs
  between IPv4 and IPv6 is shown next to the address, and the detail page
  shows the client version split into version, commit and build time
- Fix: a monitor with no tests in the last hour still shows its 24 hour
  tests per minute

### 🛒 Vendors

- A new zone "Settings" tab lets you choose whether the zone uses one DNS
  name or one name plus the numbered names (0-3)
- Links in older emails that use a numeric zone id open the zone's page

### 🧙🏼‍♀️ Admin features

- Monitor admins can set the fleet OTLP log level and the IPv4 and IPv6
  base checks, and override the log level for a single monitor
- The monitor admin list is a table per account with addresses, client,
  status and tests per minute for the last hour and day. A monitor whose
  build differs from the most common build of its version is flagged
- The audit log names what each entry is about: the server, the vendor
  zone or the monitor, with links. Vendor and monitor admins see a zone's
  or monitor's history on its page, and every staff role sees the logs on
  the servers, account and team pages, limited to the entries their roles
  allow
- Staff see an account's servers, monitors and vendor zones counted by
  state on the account page
- Support staff can let an account add servers without verifying them
- Fix: zone pages opened from the vendor admin list load in the zone's
  own account, so the sidebar, billing and forms are for that account

## prod-2026.11.2

### 🌐 User Interface & Experience

- The "Client distribution" table on the server page shows the zones that
  answered with the server's IP address instead of the clients' countries.
  The expected share from the netspeed setting now follows changes to the
  setting during the 72 hours and counts only the time the server was in
  DNS. Before, a server that had just changed its netspeed was compared
  with the new setting for the whole period
- Fix: the global zone page gives search engines `/zone` as its canonical
  URL instead of a URL that redirects twice

### 🛒 Vendors

- Fix: a zone name entered as the full hostname, such as
  `acme.pool.ntp.org`, becomes `acme` instead of `acmepoolntporg`
- Fix: the plan picker, plan upgrades and the billing portal are only
  offered to users who can manage the account's billing
- Fix: when a checkout can't start, the page says why, with a link back to
  try again and the vendor support address

### 🧙🏼‍♀️ Admin features

- Staff can connect apps to the NTP Pool with OAuth. The consent page shows
  where the app is hosted and where the sign-in returns to, and warns when
  it returns to a program on the same computer. "Connected apps" lists the
  connections and lets you revoke them
- The vendor zone rejection reason is labeled as an internal staff note and
  shown to staff on rejected zones. The vendor gets no email about it, and
  resubmitting the zone clears it
- Fix: staff who select an account they can't change see its pages without
  the forms to change it: account settings, team invitations, and the server
  edit, netspeed and verification controls
- Fix: a checkout started by staff creates the Stripe customer with the
  account member's email address instead of the staff member's, and is
  refused when the account has no member to bill or more than one

## prod-2026.11.1

### 🔒 Security

- Fix: scheduling your account for deletion signs you out on every device
  right away (thanks TheHuman00)

### 🌐 User Interface & Experience

- Fix: when a chart fails to load, the page asks you to reload instead of
  telling you to upgrade your browser
- Fix: zone URLs with extra path segments, such as `/zone/ch/1000`, give a
  404 instead of showing the global zone page
- Fix: pages tell search engines their canonical URL. Profile, scores and
  zone pages read the same in every language, so their canonical URL is the
  one without a language prefix

## prod-2026.11.0

### 🌐 User Interface & Experience

- The server chart lists monitors that are no longer assigned to the server
  in a "No longer assigned" group
- The vendor zone pages ask you to follow up if you haven't heard back within
  a month, instead of a week (thanks Philippe Coval)
- The monitor setup page says a monitor can run on the same hardware as an
  NTP Pool server; the system doesn't have a monitor check your own server
- The DNS server page no longer shows a query count for each DNS server,
  which has had no data since 2018, or the link to the query rate graphs,
  which led to a 404
- Inviting someone says whether they are already on the account or already
  have a pending invitation
- Fix: profile and zone pages work with any capitalization in the URL again,
  such as `/a/Example` or `/zone/DE`, and redirect to the name as it is
  stored. Since the database move in October those URLs gave a 404 (thanks
  Maurice)
- Fix: the support email links on the monitor and vendor pages go to the
  right address (thanks Martino Dell'Ambrogio)
- Fix: a request with a body the site can't read, such as a cut-off form
  upload, gets "400 Bad Request" instead of a server error
- Fix: entries in the pending vendor zones list no longer end in a blank line
- Fix: sending or resending an account invitation no longer times out
  while the invitation email is being sent
- Fix: the account team and invitation pages show a warning when the list
  can't be loaded, instead of an empty list, and removing a team member
  shows an error when it fails

### 🌍 Translation Updates

- Slovak translation, shown on the beta site while it is reviewed (thanks
  Matúš Kráľ)

## prod-2026.10.4

### 🌐 User Interface & Experience

- The netspeed dropdown offers the speeds the API accepts for the server. A
  server with a netspeed target above its current netspeed can choose speeds
  up to the target before it is verified
- The help form on the sign-in page is behind a "Need help signing in?"
  button
- Fix: lowering a server's netspeed below 10 Mbit removes it from the global
  zone again, and raising it to 10 Mbit or more adds it back. Since the
  2026.10.0 release a netspeed change left the global zone as it was. (thanks
  Claudio Perrone)

## prod-2026.10.3

### 🔒 Security

- Fix: user-supplied text on the public profile, add-server, check results,
  vendor and account pages is escaped before it is shown (thanks Ross Paxton)
- Fix: the login redirect only goes to pages on this site (thanks Ross Paxton)
- Stricter Content Security Policy: no inline scripts or `eval`, and scripts
  load only from a short list of hosts (thanks Ross Paxton)

### 🌐 User Interface & Experience

- The site no longer loads Google Analytics
- The error page asks you to email support with the IDs it shows
- Fix: vendor subscription and zone data is sent as JSON instead of HTML

## prod-2026.10.2

- Fix: vendor zones created before the API migration open again, and the
  admin "show" link no longer bounces back to the zone list

## prod-2026.10.1

- Adding a hostname with several addresses no longer times out; the confirm
  step reuses the checks from the first step instead of running them again
- The add-server button shows "Checking servers…" and ignores repeat clicks
- Fix: "Server already registered" shows as a warning, without a trace ID

## prod-2026.10.0

### ⚠️ Upgrade notes

- The website gets all its data from the NTP Pool API (PostgreSQL) and no
  longer connects to a database. Deploy the matching API version first; the
  site answers with a 503 page when the API is unavailable.

### 🛒 Vendors

- Checkout for tiered plans is priced for the number of devices the account
  needs, and the zone page offers a plan upgrade when the account is over its
  limit
- New and rejected zones always ask for an open-source justification when
  submitted

### 🌐 User Interface & Experience

- Account admins can resend a pending team invitation
- Error messages include a trace ID to send to support
- The comment field on the add-server page is optional and collapsed; use it
  when you need help from the support team with the addition
- Fix: a deleted server's page says it "was deleted" instead of "is scheduled
  for deletion", and its graph stays available until the history is hidden
  six months after deletion
- Fix: loading indicators with reduced motion turned on no longer show two
  messages (e.g. "Updating... Loading...")

## prod-2026.05.1

### 🧙🏼‍♀️ Admin features

- Staff can delete a specific team member's user from the team list, with a
  confirmation page; members scheduled for deletion are marked
- Fix: the staff account deletion link targets the selected user instead of
  the staff member

### 🌐 User Interface & Experience

- "Remove" on the team list is now "Remove from team"
- Fix: charts on the server and zone pages render at full size again
- Fix: "Delete user" and "Download user data" only show on accounts you are a
  member of

## prod-2026.05.0

- Fix: account deletion no longer counts deleted monitors as blockers, and says
  what is preventing the deletion

## prod-2026.04.1

- Fix: the account log page loads quickly for accounts with a long history
- Fix: notices about servers removed from the pool go to the account's users
- Fix: unknown graph URLs return 404, and old `score.png` links show the offset
  graph

## prod-2026.04.0

- Traditional Chinese (zh-tw) translation of the documentation pages
- Server graphs color offsets with the same thresholds the monitor scorer uses
- Fix: missing "was scheduled for deletion" text in Croatian and Traditional
  Chinese

## prod-2026.03.0

- Thai translation
- Updated DNS server requirements (CPU and bandwidth)
- Translation fixes for Chinese, Czech and Portuguese

## prod-2025.11.0

- Updated country names
- Fix: zone charts no longer break when a data point has no monitors
- Fix: zone charts work for zone names containing `@`

## prod-2025.09.1

- The help form on the login page sends through webform.dev
- Fix: show the API's error message when changing a server's net speed fails

## prod-2025.08.1

### 🖥️ Monitor Management

- Monitor registration improvements (better experience when re-adding monitors)
- Fix deleting monitors in Firefox (and improve UI for everyone else)
- Better error handling when deleting monitors
- Improved monitor metrics display with proper value formatting and conditional "ok" display
- HTMX-based confirm-delete modal with loading indicators for better user experience

### 🌐 User Interface & Experience

- Add number of data points to developer menu (control-d) on scores page (experimental)
- Add round trip time to "Candidate" monitors on scores page
- Bootstrap popovers for displaying RTT (Round Trip Time) data
- HTMX loading indicators with reduced motion support for better accessibility

### 🧙🏼‍♀️ Admin features

- Search working in Firefox
- Show monitors in search results
- Search for accounts with monitors (`monitors:`)
- Search for accounts with servers in a zone (`zone:xy`)
- Admin search relevance filtering with "show all results" checkbox to hide secondary results

### 🏭 Internals

- More OpenTelemetry tracing
- Increase some internal timeouts
- Added "paused" state to server_scores status enum in database schema
- CORS headers added for cross-origin HTMX requests
- Firefox-specific HTMX form submission compatibility fixes
- OpenTelemetry error spans added to internal API calls
- Monitor constraint fields added to API timeout configurations

## prod-2025.08.0

### 🖥️ Monitor Management

#### Enhanced Monitor Registration

- Streamlined monitor acceptance workflow with improved confirmation process
- User monitor deletion feature for better self-service management
- Updated monitor setup with auto-redirect and performance metrics display
- IPv4/IPv6 setup options added to monitor instructions

#### Monitor Interface Improvements

- Monitor "name" field renamed to "hostname" for clarity
- Enhanced monitor management UI with hostname display
- Performance metrics now visible in the management interface
- Improved monitor status sorting in server graphs

### 🌐 User Interface & Experience

#### Modern Web Framework

- Upgraded to Bootstrap v5 for improved mobile and desktop experience
- Modernized JavaScript loading with HTMX integration
- Added responsive navigation system with collapsible menus
- Improved mobile layout and tablet view optimizations

#### Chart & Visualization Improvements

- Enhanced server charts with better time formatting and legend sorting
- Improved chart performance with reduced transitions and debounced interactions
- Better accessibility with improved color schemes
- Cleaner x-axis date formatting and reduced tick density
- Eliminated hover state issues on charts and tables

#### Navigation & Layout

- Fixed navigation layout issues and improved responsive breakpoints
- Reduced table row padding for server graphs
- Fixed footer overflow issues and horizontal scrollbars
- Improved admin search functionality with deleted items option

### 🔒 Security & Performance

#### Content Security Policy

- Enabled Content Security Policy for enhanced security
- Optimized asset loading and removed inline styles
- Updated build system to ensure CSP compliance

#### Session Management

- Added Argon2 session key support for enhanced security
- Implemented server-side user sessions
- Made cookies httpOnly for better security

### 🌍 Internationalization

#### New Language Support

- Added Czech language support
- Added Croatian language support
- Added Sinhala language support
- Promoted Polish from testing to production

#### Translation Updates

- Updated translations for 12+ languages including Italian, Spanish, Danish, Vietnamese, Chinese, Ukrainian, Turkish, Swedish, Serbian, Russian, Portuguese, Norwegian, Dutch, Korean, Japanese, Hindi, French, Finnish, Persian, Hungarian, Hebrew, Bulgarian, Greek, and German
- Fixed translation management tools and processes

### 🛠️ Administrative Features

#### Admin Interface Improvements

- Enhanced staff search with hostname display in results
- Added account token support for better context preservation
- Improved zone edit form with duplicate button fixes
- Better admin permissions and monitor interface

#### API & Integration

- Added X-Forwarded-For header support to internal API
- Improved error handling with trace ID extraction
- Enhanced monitor admin API with better configuration options
- Added support for canonical links on all pages

### 🏗️ Infrastructure & Build

#### Build System Modernization

- Added Node.js support and modern JavaScript build integration
- Migrated charts to TypeScript with Vite build system
- Integrated SCSS and modern asset management
- Added Vite manifest integration for optimized file loading

#### Database & Performance

- Added monitors_data view for analytics
- Improved server score cleanup and optimization
- Added candidate state to server scores
- Enhanced initial server setup timing

## [beta-2025.06.0]

### 🖥️ Monitor Management Improvements

- Enhanced Monitor Registration: Streamlined monitor acceptance workflow with improved confirmation process
- Hostname Field: Monitor "name" field renamed to "hostname" for better clarity throughout the system
- API Integration: Better API integration for monitor management operations
- Admin Interface: New monitor administration pages with improved permissions and interface

### 🌍 Translation Updates

- Italian: Completed and updated Italian translation
- Spanish: Review and updates to Spanish translation
- Danish: Updated Danish translation to sync with English source
- Vietnamese: Fixed Vietnamese translation issues
- Chinese: Minor translation improvements

### 🔧 Technical Improvements

- Error Handling: Improved error templates and API error handling
- Security: Made plain cookies httpOnly for better security
- UI Framework: Added htmx for enhanced user interactions
- Navigation: Fixed management interface navigation colors after Bootstrap 5 upgrade
- Performance: Fixed caching bug on 404 pages

### 🔑 API & Database

- API Keys: Prepared new API key feature for monitors
- Database: Added missing foreign keys and improved cascade deletion
- Data Reporting: New data-api integration for DNS query count reporting
- Search: Staff can now search accounts by tokenized account ID

### 🎨 Visual Updates

- Code Blocks: Changed website code blocks from red to blue styling
- Monitor Cards: Enhanced monitor information display cards
- Installation Guide: Updated monitor installation instructions

## [prod-2024.12.1]

### Fixed

- Minor bugfixes
- Updated Norwegian Nynorsk translation
- Added keep-alive connection cache to NP::UA
