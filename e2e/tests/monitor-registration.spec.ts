import { installSession } from "../lib/auth";
import { expect, monitorFamily, test } from "../lib/fixtures";
import { bust, expectCleanPage } from "../lib/helpers";
import { monitorUrl } from "../lib/monitors";

// Accepting a monitor registration: Monitor.pm render_confirm_monitor
// (/manage/monitors/confirm/<token>). A GET shows tpl/monitors/confirm_form.html
// with the API's precheck; the POST calls AcceptRegistration and shows
// tpl/monitors/confirm_accept.html. The fixture's registration adds the
// family its monitor lacks, the precheck's "Add" case. That form has no
// location select, so the POST sends no location_code (2cfdeadd: a missing
// parameter used to make the accept call fail with "odd number of
// arguments").

test("accepting a registration adds IPv6 to an existing IPv4 monitor", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({
    monitors: [{ ipv4: { status: "testing" }, registration: { ipVersion: 6 } }],
  });
  const [monitor] = fixture.monitors;
  const ipv4 = monitorFamily(monitor, "ipv4");
  const registration = monitor.registration!;
  await installSession(context, fixture.sessionToken);

  await expectCleanPage(
    page,
    `/manage/monitors/confirm/${encodeURIComponent(registration.verificationToken)}?a=${encodeURIComponent(fixture.accountToken)}`,
  );
  const form = page.locator("#monitor-form");
  await expect(form.getByLabel("Existing Monitor")).toHaveValue(monitor.tlsName);
  await expect(form.getByLabel("IPv6 address")).toHaveValue(registration.ip);
  await expect(form).toContainText("Continuing will add the new address to the existing monitor.");
  await expect(form.locator('select[name="location_code"]')).toHaveCount(0);

  await form.getByRole("button", { name: "Continue", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Accepting Monitor" })).toBeVisible();
  await expect(page.getByText("You have accepted the monitor registration to your account.")).toBeVisible();

  // The monitor keeps its name and now has both addresses.
  await expectCleanPage(page, bust(monitorUrl(fixture.accountToken, monitor.tlsName)));
  const body = page.locator("body");
  await expect(body).toContainText(ipv4.ip);
  await expect(body).toContainText(registration.ip);
});
