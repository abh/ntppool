import { accountFormUrl } from "../lib/accounts";
import { installSession, loginAs, uniqueTestEmail } from "../lib/auth";
import { expect, test } from "../lib/fixtures";
import { bust, expectCleanPage, swapFragment } from "../lib/helpers";

const settingsPath = "/manage/account/server-settings";
const sectionSelector = "#server-settings-section";
const checkboxLabel = "Allow adding servers without verification";

test("support staff allows unverified servers and the add form appears", async ({
  page,
  context,
  fixtures,
}) => {
  const fixture = await fixtures.create({
    servers: [
      { ipVersion: 4, pendingVerification: true },
      { ipVersion: 4, pendingVerification: true },
    ],
  });
  await loginAs(context, uniqueTestEmail("server-settings-staff"), { grantStaff: true });
  const accountURL = accountFormUrl(fixture.accountToken);
  const serversURL = `/manage/servers?a=${encodeURIComponent(fixture.accountToken)}`;
  const addForm = page.locator('form[action="/manage/server/add#add"]');
  const verifyMessage = page.getByText("Please verify your servers before adding more.");
  const section = page.locator(sectionSelector);
  const checkbox = section.getByRole("checkbox", { name: checkboxLabel });
  const save = () => swapFragment(page, sectionSelector, settingsPath, "POST", () =>
    section.getByRole("button", { name: "Save", exact: true }).click(),
  );

  await expectCleanPage(page, bust(accountURL));
  await expect(section.getByRole("heading", { name: "Server Settings (Staff Only)" })).toBeVisible();

  await expectCleanPage(page, bust(serversURL));
  await expect(verifyMessage).toBeVisible();
  await expect(addForm).toHaveCount(0);

  await expectCleanPage(page, bust(accountURL));
  await expect(checkbox).not.toBeChecked();
  await checkbox.check();
  await save();
  await expect(section.getByRole("alert")).toHaveText("Server settings updated successfully");

  await expectCleanPage(page, bust(accountURL));
  await expect(checkbox).toBeChecked();
  await expect(page.locator("#logs").getByText(
    "account flags updated: allow_unverified_servers false → true",
    { exact: true },
  )).toBeVisible();

  await expectCleanPage(page, bust(serversURL));
  await expect(addForm).toBeVisible();
  await expect(verifyMessage).toHaveCount(0);

  await expectCleanPage(page, bust(accountURL));
  await checkbox.uncheck();
  await save();
  await expect(section.getByRole("alert")).toHaveText("Server settings updated successfully");

  await expectCleanPage(page, bust(serversURL));
  await expect(verifyMessage).toBeVisible();
  await expect(addForm).toHaveCount(0);
});

test("non-staff cannot see or post server settings", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, pendingVerification: true }] });
  await installSession(context, fixture.sessionToken);
  await expectCleanPage(page, bust(accountFormUrl(fixture.accountToken)));
  await expect(page.getByRole("heading", { name: "Server Settings (Staff Only)" })).toHaveCount(0);

  // Use a valid CSRF token to test the role restriction.
  const authToken = await page.locator('#account-form input[name="auth_token"]').inputValue();
  expect(authToken).toBeTruthy();
  const response = await page.request.post(`${settingsPath}?a=${encodeURIComponent(fixture.accountToken)}`, {
    form: { auth_token: authToken, allow_unverified_servers: "1" },
    maxRedirects: 0,
  });
  expect(response.status()).toBe(403);
});
