import { installSession } from "../lib/auth";
import { expect, monitorFamily, test } from "../lib/fixtures";
import { bust, expectCleanPage } from "../lib/helpers";
import { monitorUrl } from "../lib/monitors";

// The delete controls on the monitor page: tpl/monitors/show.html and
// tpl/monitors/confirm_delete_modal.html, with Monitor.pm
// render_confirm_delete (/manage/monitors/monitor/confirm-delete) and
// render_delete_monitor (POST /manage/monitors/monitor/delete). On a
// dual-stack monitor the owner can open "Delete IPv4 or IPv6 only" and delete
// one address; the other address stays and the page returns to the monitor,
// which render_delete_monitor decides from UpdateMonitorStatus's
// monitor_remains (an API that doesn't send it returns to the list). The
// fixture's session is an ordinary account member, not a monitor admin.

test("owner deletes only the IPv6 address of a dual-stack monitor", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" }, ipv6: { status: "testing" } }],
  });
  const monitor = fixture.monitors[0];
  const ipv4 = monitorFamily(monitor, "ipv4");
  const ipv6 = monitorFamily(monitor, "ipv6");
  await installSession(context, fixture.sessionToken);
  const url = monitorUrl(fixture.accountToken, monitor.tlsName);
  await expectCleanPage(page, bust(url));

  const toggle = page.getByRole("button", { name: "Delete IPv4 or IPv6 only", exact: true });
  const perAddress = page.locator(".monitor-delete-address");
  await expect(perAddress).toBeHidden();
  await toggle.click();
  await expect(perAddress).toBeVisible();

  // The confirm-delete request carries the account, so the modal and the
  // redirect after the delete stay in it.
  const deleteV6 = perAddress.getByRole("button", { name: /^Delete IPv6\b/ });
  const confirmUrl = new URL((await deleteV6.getAttribute("hx-get"))!, page.url());
  expect(confirmUrl.pathname).toBe("/manage/monitors/monitor/confirm-delete");
  expect(confirmUrl.searchParams.get("a")).toBe(fixture.accountToken);
  expect(confirmUrl.searchParams.get("id")).toBe(ipv6.idToken);
  await deleteV6.click();
  const modal = page.locator("#delete-modal");
  await expect(modal).toBeVisible();
  await expect(modal.locator(".modal-title")).toHaveText("Delete IPv6");
  await expect(modal.locator('input[name="id"]')).toHaveValue(ipv6.idToken);
  await modal.getByRole("button", { name: "Delete IPv6", exact: true }).click();

  // HX-Redirect back to the monitor, now single-stack.
  await page.waitForURL(
    (u) =>
      u.pathname === "/manage/monitors/monitor" &&
      u.searchParams.get("name") === monitor.tlsName &&
      u.searchParams.get("a") === fixture.accountToken,
  );
  await expect(toggle).toHaveCount(0);
  await expect(page.locator(".monitor-delete-address")).toHaveCount(0);
  const body = page.locator("body");
  await expect(body).toContainText(ipv4.ip);
  await expect(body).not.toContainText(ipv6.ip);
});

test("confirm-delete refuses an id that isn't the monitor or one of its addresses", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" }, ipv6: { status: "testing" } }],
  });
  const otherFixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" } }],
  });
  const [monitor] = fixture.monitors;
  const [other] = otherFixture.monitors;
  await installSession(context, fixture.sessionToken);

  const confirmUrl = (id: string) =>
    `/manage/monitors/monitor/confirm-delete?a=${encodeURIComponent(fixture.accountToken)}` +
    `&name=${encodeURIComponent(monitor.tlsName)}&id=${encodeURIComponent(id)}`;

  const ok = await page.request.get(bust(confirmUrl(monitorFamily(monitor, "ipv4").idToken)));
  expect(ok.status()).toBe(200);

  const foreign = await page.request.get(bust(confirmUrl(monitorFamily(other, "ipv4").idToken)));
  expect(foreign.status()).toBe(404);
});

// The API is the guard: UpdateMonitorStatus takes only ids of the named
// monitor. Its answer for another account's id isn't pinned down here (it is
// CodeInternal today; 8.6 changes that), only that the page shows the error
// and both monitors keep their addresses.
test("a delete POST with another account's id shows the error and deletes nothing", async ({
  page,
  context,
  browser,
  fixtures,
}) => {
  const fixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" }, ipv6: { status: "testing" } }],
  });
  const otherFixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" } }],
  });
  const [monitor] = fixture.monitors;
  const [other] = otherFixture.monitors;
  const foreign = monitorFamily(other, "ipv4");
  await installSession(context, fixture.sessionToken);
  const url = monitorUrl(fixture.accountToken, monitor.tlsName);
  await expectCleanPage(page, bust(url));
  const authToken = await page.locator('input[name="auth_token"]').first().inputValue();

  const response = await page.request.post("/manage/monitors/monitor/delete", {
    headers: { "HX-Request": "true" },
    form: { a: fixture.accountToken, auth_token: authToken, name: monitor.tlsName, id: foreign.idToken },
    maxRedirects: 0,
  });
  expect(response.headers()["hx-redirect"], "no redirect after a refused delete").toBeUndefined();
  const fragment = await response.text();
  expect(fragment).toContain('class="alert alert-danger"');
  expect(fragment).toContain("Error:");

  // The account's own monitor is untouched.
  await expectCleanPage(page, bust(url));
  const body = page.locator("body");
  await expect(body).toContainText(monitorFamily(monitor, "ipv4").ip);
  await expect(body).toContainText(monitorFamily(monitor, "ipv6").ip);

  // So is the other account's.
  const otherContext = await browser.newContext();
  try {
    await installSession(otherContext, otherFixture.sessionToken);
    const otherPage = await otherContext.newPage();
    await expectCleanPage(otherPage, bust(monitorUrl(otherFixture.accountToken, other.tlsName)));
    await expect(otherPage.locator("body")).toContainText(foreign.ip);
  } finally {
    await otherContext.close();
  }
});
