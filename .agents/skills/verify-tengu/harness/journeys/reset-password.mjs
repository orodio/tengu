import { run, softCheck, goLive, proof, mustHold, flash, mailLink, email, registerUser, signIn, signOut, signedIn, PASSWORD } from "../lib.mjs";

const NEW_PASSWORD = "verify-new-pass-5678";

await run(async ({ page, context }) => {
  const addr = email("reset");
  await registerUser(page, addr);

  const other = await context.browser().newContext({ baseURL: process.env.BASE_URL });
  const otherPage = await other.newPage();
  await signIn(otherPage, addr, PASSWORD);
  await otherPage.waitForURL((u) => u.pathname === "/");
  mustHold(await signedIn(otherPage), "second browser signed in before reset");

  await signOut(page);
  await goLive(page, "/reset");
  const req = page.locator("#user-password-request-password-reset-token");
  await req.getByRole("textbox", { name: "Email" }).fill(addr);
  await req.getByRole("button", { name: /reset/i }).click();
  await page.waitForTimeout(1000);
  await proof(page, "reset-requested");

  const link = await mailLink(page, addr, /Reset your password/, /\/password-reset\//);
  await goLive(page, link);
  await proof(page, "reset-form");
  await page.getByRole("textbox", { name: "Password", exact: true }).fill(NEW_PASSWORD);
  await page.getByRole("textbox", { name: "Password Confirmation" }).fill(NEW_PASSWORD);
  await page.getByRole("button", { name: /reset/i }).click();
  await page.waitForURL((u) => u.pathname === "/");
  await proof(page, "after-reset");
  mustHold((await flash(page)).join(" ").includes("Your password has successfully been reset"), "flash says reset");
  softCheck(await signedIn(page), "reset signs the user in");

  if (await signedIn(page)) await signOut(page);
  await signIn(page, addr, PASSWORD);
  await page.waitForTimeout(1500);
  mustHold(!(await signedIn(page)), "old password rejected after reset");
  await signIn(page, addr, NEW_PASSWORD);
  await page.waitForURL((u) => u.pathname === "/");
  mustHold(await signedIn(page), "new password signs in");

  const stillIn = await signedIn(otherPage);
  await proof(otherPage, "other-browser-after-reset", `signed in: ${stillIn}`);
  softCheck(!stillIn, "session signed in before the reset is logged out");

  await signOut(page);
  await goLive(page, link);
  await page.getByRole("textbox", { name: "Password", exact: true }).fill("verify-third-pass-9");
  await page.getByRole("textbox", { name: "Password Confirmation" }).fill("verify-third-pass-9");
  await page.getByRole("button", { name: /reset/i }).click();
  await page.waitForTimeout(1500);
  await proof(page, "reuse-reset-link");
  mustHold(!(await signedIn(page)), "reusing the reset link does not sign in");
  await other.close();
});
