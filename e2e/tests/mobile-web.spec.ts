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

test("mobile navigation restores focus and keeps collapsed translations out of the tab order", async ({ page }) => {
  await page.goto("/en/use.html");
  const toggle = page.locator(".mobile-nav-toggle");
  const drawer = page.getByRole("dialog");
  await toggle.focus();
  await page.keyboard.press("Enter");
  await expect(drawer.getByRole("button", { name: "Close navigation" })).toBeFocused();
  await expect(toggle).toHaveAttribute("aria-expanded", "true");
  await expect(drawer).toBeVisible();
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
      monitors: [{ id: 1, name: "Example monitor", type: "monitor", status: "active", score: 19, ts: "2025-12-01T00:00:00Z" }],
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
  }
});

test.describe("with JavaScript disabled", () => {
  test.use({ javaScriptEnabled: false });

  test("mobile score pages keep site navigation and the graph fallback", async ({ page }) => {
    const serverIP = process.env.NTP_SCORES_TEST_IP || "216.239.35.4";
    await page.goto(`/scores/${serverIP}`);
    await expect(page.getByRole("navigation", { name: "Menu" }).getByRole("link", { name: "Use the pool" })).toBeVisible();
    await expect(page.locator(".mobile-nav-toggle")).toBeHidden();
    await expect(page.locator("#graph_noscript img")).toBeVisible();
    await expectNoPageOverflow(page);
  });
});
