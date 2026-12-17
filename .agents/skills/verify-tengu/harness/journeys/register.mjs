import { run, goLive, proof, mustHold, flash, mailLink, email, db, signedIn, PASSWORD } from "../lib.mjs";

await run(async ({ page }) => {
  const addr = email("register");
  await goLive(page, "/register");
  const form = page.locator("#user-password-register-with-password");
  await form.getByRole("textbox", { name: "Email" }).fill(addr);
  await form.getByRole("textbox", { name: "Password", exact: true }).fill(PASSWORD);
  await form.getByRole("textbox", { name: "Password Confirmation" }).fill(PASSWORD);
  await proof(page, "filled", addr);
  await form.getByRole("button", { name: "Register" }).click();
  await page.waitForURL((u) => u.pathname === "/");
  await proof(page, "after-register");
  mustHold((await flash(page)).join(" ").includes("You are now signed in"), "flash says signed in");
  mustHold(await signedIn(page), "session is signed in (/sign-in redirects to /)");

  let [row] = db(`select confirmed_at is not null as confirmed from users where email = '${addr}'`);
  mustHold(row && row.confirmed === false, "users row exists, unconfirmed");

  const link = await mailLink(page, addr, /Confirm your email/, /\/confirm_new_user\//);
  await goLive(page, link);
  await proof(page, "confirm-page");
  await page.getByRole("button", { name: /confirm/i }).click();
  await page.waitForURL((u) => u.pathname === "/");
  await proof(page, "after-confirm");
  mustHold((await flash(page)).join(" ").includes("Your email address has now been confirmed"), "flash says confirmed");
  [row] = db(`select confirmed_at is not null as confirmed from users where email = '${addr}'`);
  mustHold(row.confirmed === true, "users.confirmed_at is set");

  const ctx2 = await page.context().browser().newContext({ baseURL: process.env.BASE_URL });
  const p2 = await ctx2.newPage();
  await goLive(p2, "/register");
  const f2 = p2.locator("#user-password-register-with-password");
  await f2.getByRole("textbox", { name: "Email" }).fill(addr);
  await f2.getByRole("textbox", { name: "Password", exact: true }).fill(PASSWORD);
  await f2.getByRole("textbox", { name: "Password Confirmation" }).fill(PASSWORD);
  await f2.getByRole("button", { name: "Register" }).click();
  await p2.waitForTimeout(1500);
  await proof(p2, "duplicate-email");
  mustHold(new URL(p2.url()).pathname === "/register", "duplicate registration stays on /register");
  [row] = db(`select count(*)::int as n from users where email = '${addr}'`);
  mustHold(row.n === 1, "still exactly one users row for the email");
  await ctx2.close();
});
