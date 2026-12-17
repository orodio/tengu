import { chromium } from "playwright-core";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export const BASE_URL = must("BASE_URL");
export const RUN_ID = must("RUN_ID");
export const EVIDENCE_DIR = must("EVIDENCE_DIR");
mkdirSync(EVIDENCE_DIR, { recursive: true });

function must(name) {
  const v = process.env[name];
  if (!v) throw new Error(`${name} unset: run journeys through bin/drive`);
  return v;
}

export const email = (tag) => `verify+${RUN_ID}-${tag}-${Date.now()}@example.com`;
export const PASSWORD = "verify-pass-1234";

export async function open() {
  const browser = await chromium.launch({
    executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
    headless: process.env.HEADED ? false : true,
  });
  const context = await browser.newContext({ baseURL: BASE_URL });
  const page = await context.newPage();
  const consoleErrors = [];
  page.on("console", (m) => m.type() === "error" && consoleErrors.push(m.text()));
  page.on("pageerror", (e) => consoleErrors.push(String(e)));
  return { browser, context, page, consoleErrors };
}

export async function goLive(page, path) {
  await page.goto(path);
  await page.locator("[data-phx-main].phx-connected, [data-phx-session].phx-connected").first().waitFor();
}

let stepNo = 0;
export async function proof(page, name, note = "") {
  const base = join(EVIDENCE_DIR, `${String(++stepNo).padStart(2, "0")}-${name}`);
  writeFileSync(`${base}.aria.txt`, `url: ${page.url()}\n${note ? `note: ${note}\n` : ""}\n${await page.locator("body").ariaSnapshot()}\n`);
  await page.screenshot({ path: `${base}.png`, fullPage: true });
  console.log(`proof ${base}.{aria.txt,png}  ${page.url()}  ${note}`);
}

export function mustHold(cond, msg) {
  if (!cond) throw new Error(`EXPECTATION FAILED: ${msg}`);
  console.log(`ok   ${msg}`);
}
const softFailures = [];
export function softCheck(cond, msg) {
  if (cond) console.log(`ok   ${msg}`);
  else { console.log(`FAIL ${msg}`); softFailures.push(msg); }
}

export function flash(page) {
  return page.locator("#flash-group [role=alert], #flash-group .alert, [id^=flash-]").allInnerTexts();
}

// Swoosh dev mailbox (/dev/mailbox) is per server instance, newest first.
export async function mailLink(page, to, subjectRe, pathRe) {
  const res = await page.request.get("/dev/mailbox/json");
  const { data } = await res.json();
  const mail = data.find((m) => m.to.some((t) => t === to || t.endsWith(`<${to}>`)) && subjectRe.test(m.subject));
  if (!mail) throw new Error(`no email to ${to} matching ${subjectRe}`);
  const url = (mail.html_body.match(/href="([^"]+)"/g) || []).map((h) => h.slice(6, -1)).find((u) => pathRe.test(u));
  if (!url) throw new Error(`email "${mail.subject}" has no link matching ${pathRe}`);
  writeFileSync(join(EVIDENCE_DIR, `mail-${mail.subject.replace(/\W+/g, "_")}.json`), JSON.stringify(mail, null, 2));
  return new URL(url).pathname;
}

export async function run(fn) {
  const ctx = await open();
  try {
    await fn(ctx);
    softCheck(ctx.consoleErrors.length === 0, `no browser console errors (${ctx.consoleErrors.join(" | ")})`);
    if (softFailures.length) throw new Error(`${softFailures.length} soft check(s) failed: ${softFailures.join("; ")}`);
    console.log(`PASS  evidence: ${EVIDENCE_DIR}`);
  } catch (e) {
    await proof(ctx.page, "failure", String(e.message)).catch(() => {});
    console.error(`FAIL  ${e.message}\n      evidence: ${EVIDENCE_DIR}`);
    process.exitCode = 1;
  } finally {
    await ctx.browser.close();
  }
}

import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
export function db(sql) {
  const bin = fileURLToPath(new URL("../bin/db", import.meta.url));
  return JSON.parse(execFileSync(bin, [sql, RUN_ID], { encoding: "utf8" }));
}

export async function registerUser(page, addr, password = PASSWORD) {
  await goLive(page, "/register");
  const form = page.locator("#user-password-register-with-password");
  await form.getByRole("textbox", { name: "Email" }).fill(addr);
  await form.getByRole("textbox", { name: "Password", exact: true }).fill(password);
  await form.getByRole("textbox", { name: "Password Confirmation" }).fill(password);
  await form.getByRole("button", { name: "Register" }).click();
  await page.waitForURL((u) => u.pathname === "/");
}

export async function signIn(page, addr, password) {
  await goLive(page, "/sign-in");
  const form = page.locator("#user-password-sign-in-with-password");
  await form.getByRole("textbox", { name: "Email" }).fill(addr);
  await form.getByRole("textbox", { name: "Password" }).fill(password);
  await form.getByRole("button", { name: "Sign in" }).click();
}

export async function signedIn(page) {
  await page.goto("/sign-in");
  await page.waitForLoadState("networkidle");
  return new URL(page.url()).pathname === "/";
}

export async function signOut(page) {
  await goLive(page, "/sign-out");
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.waitForURL((u) => u.pathname === "/");
}
