import { expect, test, type Page } from "@playwright/test";

test.use({
  hasTouch: true,
  isMobile: true,
  viewport: { width: 390, height: 844 },
});

async function expectNoPageOverflow(page: Page) {
  await expect.poll(() => page.evaluate(() => {
    const root = document.documentElement;
    return root.scrollWidth - root.clientWidth;
  })).toBeLessThanOrEqual(1);
}

test("mobile homepage puts the usage paragraph between its actions and zone list", async ({ page }) => {
  await page.goto("/en/");
  await expect(page.locator('meta[name="viewport"]')).toHaveAttribute("content", "width=device-width, initial-scale=1");
  const actions = page.locator(".home-actions");
  const usage = page.locator(".home-intro > p").filter({ hasText: "The pool is being used by" });
  const activity = page.locator("#activity");
  await expect(actions.getByRole("link", { name: "Use the pool" })).toBeVisible();
  await expect(actions.getByRole("link", { name: "Join the pool" })).toBeVisible();
  await expect(usage).toBeVisible();
  const [actionsBox, usageBox, activityBox] = await Promise.all([
    actions.boundingBox(), usage.boundingBox(), activity.boundingBox(),
  ]);
  expect(actionsBox!.y + actionsBox!.height).toBeLessThanOrEqual(usageBox!.y);
  expect(usageBox!.y + usageBox!.height).toBeLessThanOrEqual(activityBox!.y);
  await expectNoPageOverflow(page);
  await activity.getByRole("link", { name: "North America", exact: true }).tap();
  await expect(page).toHaveURL(/\/zone\/north-america$/);
});

test("mobile homepage keeps the banner above navigation and compacts the server list", async ({ page }) => {
  await page.goto("/en/");
  const header = page.locator("#hd");
  const banner = header.getByRole("alert");
  const logo = header.getByRole("link", { name: "NTP Pool Project" });
  const menu = header.getByRole("button", { name: "Menu" });
  await expect(banner).toBeVisible();
  await expect(header).toHaveCSS("border-top-width", "0px");
  const [bannerBox, logoBox, menuBox] = await Promise.all([
    banner.boundingBox(), logo.boundingBox(), menu.boundingBox(),
  ]);
  expect(bannerBox!.y + bannerBox!.height).toBeLessThanOrEqual(Math.min(logoBox!.y, menuBox!.y));

  const rows = page.locator("#servers .area:not(.area-summary)");
  // The stack seeds a single populated region. Add a second row to test the
  // regional grid alongside the full-width Global summary.
  await rows.first().evaluate(row => row.after(row.cloneNode(true)));
  const [firstRow, secondRow] = [rows.nth(0), rows.nth(1)];
  await expect(firstRow).toBeVisible();
  await expect(secondRow).toBeVisible();
  expect((await firstRow.boundingBox())!.y).toBe((await secondRow.boundingBox())!.y);
  // WebKit with a visible 18 px scrollbar evaluates the 375 px SE layout
  // against 357 px, so exercise the equivalent available viewport width.
  await page.setViewportSize({ width: 357, height: 667 });
  expect((await firstRow.boundingBox())!.y).toBe((await secondRow.boundingBox())!.y);
  const summary = page.locator("#servers .area-summary").first();
  expect((await summary.boundingBox())!.width).toBe((await page.locator("#servers").boundingBox())!.width);
  await expectNoPageOverflow(page);
  await page.setViewportSize({ width: 320, height: 700 });
  expect((await firstRow.boundingBox())!.y).toBeLessThan((await secondRow.boundingBox())!.y);
  await expectNoPageOverflow(page);
});

test("mobile homepage actions use matching normal and hover colors", async ({ page }) => {
  await page.goto("/en/");
  const actions = page.locator(".home-actions");
  const use = actions.getByRole("link", { name: "Use the pool" });
  const join = actions.getByRole("link", { name: "Join the pool" });
  const normalBackground = await use.evaluate(link => getComputedStyle(link).backgroundColor);
  await expect(join).toHaveCSS("background-color", normalBackground);
  await expect(join).toHaveCSS("color", await use.evaluate(link => getComputedStyle(link).color));
  await use.hover();
  await expect(use).toHaveCSS("color", "rgb(255, 255, 255)");
  await expect(use).toHaveCSS("background-color", "rgb(22, 67, 97)");
  await join.hover();
  await expect(join).toHaveCSS("color", "rgb(255, 255, 255)");
  await expect(join).toHaveCSS("background-color", "rgb(22, 67, 97)");
});

test("mobile navigation restores focus and keeps collapsed translations out of the tab order", async ({ page }) => {
  await page.goto("/en/use.html");
  const toggle = page.locator(".mobile-nav-toggle");
  const drawer = page.getByRole("dialog");
  await toggle.focus();
  await page.keyboard.press("Enter");
  await expect(drawer.getByRole("button", { name: "Close navigation" })).toBeFocused();
  await expect(toggle).toHaveAttribute("aria-expanded", "true");
  await expect(drawer).toBeVisible();
  const mainLinks = drawer.locator(".site-nav a");
  const bodyFont = await page.locator("body").evaluate(body => getComputedStyle(body).fontFamily);
  await expect(mainLinks.first()).toHaveCSS("font-family", bodyFont);
  await expect(mainLinks.first()).toHaveCSS("font-variant", "normal");
  const [firstLink, secondLink] = await Promise.all([
    mainLinks.nth(0).boundingBox(), mainLinks.nth(1).boundingBox(),
  ]);
  expect(firstLink!.height).toBeGreaterThanOrEqual(44);
  expect(secondLink!.y - firstLink!.y - firstLink!.height).toBeLessThanOrEqual(1);
  const translations = drawer.getByText("Translations", { exact: true });
  const german = drawer.locator('a[href="/de/use.html"]');
  await expect(german).toBeHidden();
  await translations.focus();
  await page.keyboard.press("Tab");
  await expect(drawer.getByRole("link", { name: "NTP Pool Project" })).toBeFocused();
  await page.keyboard.press("Escape");
  await expect(toggle).toBeFocused();
  await expect(drawer).toBeHidden();
  await toggle.tap();
  await translations.tap();
  await german.tap();
  await expect(page).toHaveURL(/\/de\/use.html$/);
  await expectNoPageOverflow(page);
  await toggle.tap();
  await expect(drawer.getByRole("link", { name: "Wie kann man pool.ntp.org benutzen?" })).toBeVisible();
  await expect(drawer.getByRole("link", { name: "Wie kann man sich an pool.ntp.org beteiligen?" })).toBeVisible();
  await page.goto("/de/");
  const actions = page.locator(".home-actions");
  await expect(actions.getByRole("link", { name: "Wie kann man pool.ntp.org benutzen?" })).toBeVisible();
  await expect(actions.getByRole("link", { name: "Wie kann man sich an pool.ntp.org beteiligen?" })).toBeVisible();
  await expectNoPageOverflow(page);
  await page.goto("/en/use.html");
  await expect.poll(() => page.locator("#mainbar pre").evaluateAll(
    examples => examples.some(example => example.scrollWidth > example.clientWidth),
  )).toBe(true);
  await expectNoPageOverflow(page);

  await page.goto("/ar/");
  await expectNoPageOverflow(page);
  await toggle.tap();
  await expect(drawer).toBeVisible();
  await expectNoPageOverflow(page);
  await page.setViewportSize({ width: 768, height: 390 });
  await expect(drawer).toBeHidden();
  await expect(page.locator("#sidebar")).toBeVisible();
  await expect(page.locator("body")).not.toHaveClass(/mobile-nav-open/);
});

test("the zone and score charts fit a narrow phone after rendering", async ({ page }) => {
  const serverIP = process.env.NTP_SCORES_TEST_IP || "216.239.35.4";
  const timestamps = [1764547200, 1764633600, 1764720000];
  // The disposable stack does not collect history. Supply chart data while
  // exercising the real pages, styles and chart components.
  await page.route("**/zone/europe.json?*", route => route.fulfill({
    json: {
      history: timestamps.map((ts, index) => ({ ts, iv: "v4", rc: 950, ac: 840 + index, w: 12000 })),
    },
  }));
  await page.route(`**/scores/${serverIP}/json?*`, route => route.fulfill({
    json: {
      server: { ip: serverIP },
      history: timestamps.map(ts => ({ ts, offset: 0.001, score: 19, step: 1, monitor_id: 1 })),
      monitors: [{ id: 1, name: "Example monitor", type: "monitor", status: "candidate", score: 19, ts: "2025-12-01T00:00:00Z", avg_rtt: 8.5 }],
    },
  }));
  for (const [url, chart] of [
    ["/zone/europe", "ntp-zone-chart"],
    [`/scores/${serverIP}`, "ntp-server-chart"],
  ]) {
    await page.setViewportSize({ width: 320, height: 700 });
    await page.goto(url);
    const plot = page.locator(`${chart} .chart-container svg`);
    await expect(plot).toBeVisible();
    await expect.poll(() => plot.evaluate((svg, hostSelector) => (
      Number(svg.getAttribute("width")) - svg.closest(hostSelector)!.clientWidth
    ), chart)).toBeLessThanOrEqual(1);
    await expectNoPageOverflow(page);

    const portraitWidth = Number(await plot.getAttribute("width"));
    await page.setViewportSize({ width: 700, height: 320 });
    await expect.poll(async () => Number(await plot.getAttribute("width"))).toBeGreaterThan(portraitWidth);
    await expectNoPageOverflow(page);

    if (chart === "ntp-server-chart") {
      const popover = page.getByRole("tooltip").filter({ hasText: "RTT: 8.5ms" });
      const rtt = page.getByRole("button", { name: "Example monitor" });
      await expect.poll(() => rtt.evaluate(element =>
        Boolean(Reflect.get(window, "bootstrap")?.Popover?.getInstance(element))
      )).toBe(true);
      await rtt.tap();
      await expect(popover).toBeVisible();
      await rtt.tap();
      await expect(popover).toHaveCount(0);
      await rtt.tap();
      await expect(popover).toBeVisible();
      await page.locator(".score-history-help > p").tap();
      await expect(popover).toHaveCount(0);
      await rtt.tap();
      await expect(popover).toBeVisible();
      await page.setViewportSize({ width: 320, height: 700 });
      await expect.poll(async () => Number(await plot.getAttribute("width"))).toBe(portraitWidth);
      await expect(popover).toHaveCount(0);
      await expectNoPageOverflow(page);
    }
  }
});

test.describe("with JavaScript disabled", () => {
  test.use({ javaScriptEnabled: false });

  test("mobile score pages keep site navigation and the graph fallback", async ({ page }) => {
    const serverIP = process.env.NTP_SCORES_TEST_IP || "216.239.35.4";
    await page.goto(`/scores/${serverIP}`);
    const nav = page.getByRole("navigation", { name: "Menu" });
    await expect(nav.getByRole("link", { name: "Use the pool" })).toBeVisible();
    await expect(nav.getByRole("link", { name: "News" })).toBeVisible();
    const german = nav.getByRole("link", { name: "Deutsch" });
    await expect(german).toBeHidden();
    await nav.getByText("Translations", { exact: true }).tap();
    await expect(german).toBeVisible();
    await expect(page.locator(".mobile-nav-toggle")).toBeHidden();
    await expect(page.locator("#graph_noscript img")).toBeVisible();
    await expectNoPageOverflow(page);
  });
});
