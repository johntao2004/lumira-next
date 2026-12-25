# ADR-004: REST API Naming, Namespace Taxonomy & Frontend Gateway Standard

## Context
A full-stack audit of all 51 Spring `@RestController` classes (143 HTTP endpoints) and 223 frontend call sites showed strong REST hygiene (0 `camelCase`/`snake_case` path segments, 0 CRUD verb path segments, and a unified frontend gateway in `apps/web/src/platform/api/client.ts`). However, 4 outlier top-level prefixes (`/api/mfa/*`, `/api/feedback/*`, `/api/dictionaries/*`, `/api/plugins/*`) diverged from the core 4-namespace taxonomy.

## Decision
1. **Five Canonical Top-Level Namespaces**:
   - `/api/public/*` — Anonymous public bootstrap, branding, captcha, and discovery reads (5 endpoints)
   - `/api/auth/*` — Session lifecycle, login, passkey, password reset, and CSRF (18 endpoints)
   - `/api/account/*` — Authenticated current-user self-service profile, security, and preferences (25 endpoints)
   - `/api/platform/*` — Permission-guarded management & administration operations (85 endpoints)
   - `/api/plugins/{pluginId}/*` — External third-party webhooks and payment callbacks (2 endpoints)
2. **Strict Path & Method Naming Rules**:
   - All static path segments MUST be lowercase `kebab-case` (`[a-z0-9-]+`). No `camelCase`, `snake_case`, or trailing slashes.
   - Use HTTP methods (`GET`/`POST`/`PUT`/`PATCH`/`DELETE`) for CRUD semantics; never embed CRUD verbs (`/get`, `/create`, `/update`, `/delete`, `/list`, `/add`, `/remove`) as path segments.
3. **Grandfathered Legacy Prefixes (Frozen — Zero Expansion Allowed)**:
   - `/api/mfa/*` (4 endpoints), `/api/feedback/*` (2 endpoints), and `/api/dictionaries/{code}/items*` (2 endpoints) are explicitly frozen in `tests/api-contract-governance.test.mjs`. Any net-new MFA, feedback, or dictionary endpoints MUST use `/api/account/*` or `/api/platform/*`.
4. **Unified Frontend Gateway**:
   - All frontend JSON/mutation/upload calls MUST route through `apps/web/src/platform/api/client.ts` (`api`, `mutate`, `apiBlob`, `upload`) so CSRF tokens, credentials, `X-Lumira-Authorization-Context-Revision`, and stale-session aborts stay consistent.
