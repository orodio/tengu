import { run, proof, mustHold, flash, email, registerUser, signIn, signOut, goLive, signedIn, PASSWORD } from "../lib.mjs";

await run(async ({ page, context }) => {
  const addr = email("signin");
  await registerUser(page, addr);

  await goLive(page, "/sign-out");
  await proof(page, "sign-out-confirm");
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.waitForURL((u) => u.pathname === "/");
  await proof(page, "after-sign-out");
  mustHold((await flash(page)).join(" ").includes("You are now signed out"), "flash says signed out");
  mustHold(!(await signedIn(page)), "session is signed out (/sign-in renders)");

  await signIn(page, addr, "wrong-password-999");
  await page.waitForTimeout(1500);
  await proof(page, "wrong-password");
  mustHold(new URL(page.url()).pathname === "/sign-in", "wrong password stays on /sign-in");
  mustHold(!(await signedIn(page)), "wrong password does not sign in");

  await signIn(page, addr, PASSWORD);
  await page.waitForURL((u) => u.pathname === "/");
  await proof(page, "after-sign-in");
  mustHold((await flash(page)).join(" ").includes("You are now signed in"), "flash says signed in");
  mustHold(await signedIn(page), "session is signed in");
});
