# ADR-002: Platform Core vs. Optional Extensions vs. Independent Subsystems

- **Status**: Accepted (2026-12-24)
- **Context**: `lumira-next` evolved into 25 PF4J runtime-packaged plugins, including core infrastructure domains (directory, authentication, audit, notifications, files, navigation, site settings). While runtime hot-plugging adds significant complexity, production deployments already lock the module graph (`LUMIRA_PLUGINS_FIXED_GRAPH=true`). Going forward, `lumira-next` will serve as the shared foundation for multiple independent business systems (e.g., Finance/ERP, CRM, OA).

## Decision

We standardize on a **three-layer architecture**:

1. **Platform Core (`plugins/module-tiers.json -> platformCore`, 15 modules)**
   - Identity/directory, authentication, audit, notifications, navigation, dictionaries, site/profile/delivery settings, file management/retention, events, and monitoring.
   - Always shipped as an immutable, fixed module graph in production (`LUMIRA_PLUGINS_FIXED_GRAPH=true`). Production environments must not hot-uninstall core modules.
2. **Optional Extensions (`plugins/module-tiers.json -> optionalExtensions`, 9 modules)**
   - Product-optional capabilities: payment channels (`payment-core`, `wechat-pay`, `alipay-pay`), `ai`, `mfa`, `sensitive-words`, `localization`, `feedback`, and `cluster-runtime`.
   - Excluded from default `plugins/bootstrap.json` startup; enabled or disabled per deployment profile and compiled strictly against `framework/*` public contracts (never host implementation sources).
3. **Independent Business Subsystems (`examples/independent-notes` template)**
   - New business verticals (Finance/ERP, CRM, OA, supply chain, etc.) **must not** be added as in-process PF4J plugins inside `lumira-next`.
   - Each business system lives in its own repository, database schema/instance, and deployment unit, depending only on versioned `framework/` artifacts (`com.lumira:platform-contracts`, `com.lumira:payment-sdk`, etc.) and integrating at the edge/portal layer.

## Automated Guardrails

- `tests/architecture-governance.test.mjs` enforces:
  - 100% classification of `plugins/*/plugin.json` in `plugins/module-tiers.json`;
  - `plugins/bootstrap.json` matches `platformCore` 1-to-1 (no optional extensions in default bootstrap);
  - Production manifests (`deploy/compose.yml`, `deploy/server.Dockerfile`, `deploy/kubernetes/kustomization.yaml`) pin `LUMIRA_PLUGINS_FIXED_GRAPH=true`;
  - Every plugin `@RestController` endpoint is explicitly declared in `plugin.json` `apiRules` with non-empty `authorities` (unless explicitly marked `publicAccess: true`).
- `FrameworkApiStabilityTest` locks public FQN and method contracts in `framework/platform-contracts`, `framework/plugin-sdk`, and `framework/payment-sdk`.
