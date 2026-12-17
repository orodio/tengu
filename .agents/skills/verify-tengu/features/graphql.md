# GraphQL API

API clients query Tengu over GraphQL at `/gql`. Today the schema has one sample query, `sayHello`, and no Ash domains are exposed.

## Sub-features

- `gql-query` answers `{ sayHello }` with `"Hello from AshGraphql!"`.
- `gql-error` answers an unknown field with a GraphQL `errors` array.
- `gql-bearer` accepts a request with an invalid bearer token on a public query (the actor is just absent).
- `gql-playground` serves GraphiQL at `/gql/playground`.

## How to get to it (user POV)

- `POST /gql` with JSON `{"query": "..."}`, with an optional `Authorization: Bearer <jwt>`.
- Open `/gql/playground` in a browser.

## Driving it with verify-tengu

Preconditions:

- Doctor passes.

- **Query.** `curl -s $BASE_URL/gql -H 'content-type: application/json' -d '{"query":"{ sayHello }"}'` returns `{"data":{"sayHello":"Hello from AshGraphql!"}}`.
- **Error.** Query `{ noSuchField }`. The response has a non-empty `errors`.
- **Bearer.** Send `Authorization: Bearer not-a-real-token`. The response is still 200 for the public query.
- **Playground.** `GET /gql/playground` with `Accept: text/html` returns 200.
- **Run it.** `$S/bin/drive graphql $RUN_ID` (HTTP only, no browser). Evidence goes to `evidence/graphql/*.json`.

## Gotchas

- `BASE_URL` comes from `tmp/verify-tengu/$RUN_ID/env`. Source it before using curl by hand.
- When Ash domains are added to `TenguWeb.GraphqlSchema`, add their queries and mutations here, and authenticate with a JWT from a real sign-in, never a minted one.
