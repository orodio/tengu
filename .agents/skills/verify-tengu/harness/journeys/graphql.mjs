import { writeFileSync } from "node:fs";
import { BASE_URL, EVIDENCE_DIR, mustHold } from "../lib.mjs";

async function gql(query, headers = {}) {
  const res = await fetch(`${BASE_URL}/gql`, {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify({ query }),
  });
  return { status: res.status, body: await res.json() };
}

try {
  const hello = await gql("{ sayHello }");
  writeFileSync(`${EVIDENCE_DIR}/say-hello.json`, JSON.stringify(hello, null, 2));
  mustHold(hello.status === 200 && hello.body.data?.sayHello === "Hello from AshGraphql!", "sayHello returns greeting");

  const bad = await gql("{ noSuchField }");
  writeFileSync(`${EVIDENCE_DIR}/unknown-field.json`, JSON.stringify(bad, null, 2));
  mustHold(Array.isArray(bad.body.errors) && bad.body.errors.length > 0, "unknown field returns GraphQL errors");

  const badToken = await gql("{ sayHello }", { authorization: "Bearer not-a-real-token" });
  writeFileSync(`${EVIDENCE_DIR}/bad-bearer.json`, JSON.stringify(badToken, null, 2));
  mustHold(badToken.status === 200, `invalid bearer on a public query still answers (status ${badToken.status})`);

  const page = await fetch(`${BASE_URL}/gql/playground`, { headers: { accept: "text/html" } });
  mustHold(page.status === 200, "GraphiQL playground serves at /gql/playground");
  console.log(`PASS  evidence: ${EVIDENCE_DIR}`);
} catch (e) {
  console.error(`FAIL  ${e.message}\n      evidence: ${EVIDENCE_DIR}`);
  process.exitCode = 1;
}
