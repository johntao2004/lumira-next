# ADR-003: Database Squashed Baseline & Optional Plugin Schema Isolation

## Context
The host database baseline (`backend/src/main/resources/db/migration/B52__platform_initialization.sql`) was previously dumped verbatim via `pg_dump` (5,928 lines, 91 tables), mixing 59 empty `TABLE DATA` boilerplate sections and optional extension plugin tables (`ai`, `localization`, `sensitive-words`) into the host core initialization script.

## Decision (Aligned with Industry Standard: GitLab / Stripe / Flyway)
1. **Single Squashed Baseline for Fresh Installs**: `B52__platform_initialization.sql` remains the single declarative initialization baseline for fresh environments (zero historical `V1..V51` replay), stripped of empty `pg_dump` noise and non-core extension schemas.
2. **Immutable Forward-Only Migrations for Live Production**: Once a baseline or plugin migration is released, never mutate published production history; append immutable forward-only `V__` migrations and periodically squash into a new baseline for fast cold starts.
3. **Optional Plugin Schema Isolation**: Extension plugins own their own tables, functions, triggers, and seed data inside `plugins/<id>/migrations/V*__plugin_initialization.sql` + `initialization.json` using idempotent DDL (`IF NOT EXISTS` / `CREATE OR REPLACE` / `ON CONFLICT DO NOTHING`):
   - `ai`: `platform_ai_provider`, `platform_ai_conversation_share`, `platform_ai_pending_action`
   - `localization`: `platform_localization_locale`, `platform_localization_entry`, `platform_localization_release`
   - `sensitive-words`: `platform_sensitive_word`, `platform_sensitive_word_revision`, `platform_sensitive_role_policy`, `platform_content_policy_hit`, and `platform_bump_sensitive_word_revision()`
4. **Deferred Core Couplings (Tracked Explicitly)**: `platform_feedback*` (referenced by `FileRepository`) and `platform_mfa_recovery_*` (referenced by `MfaRecoveryTicketService` / `MfaOfflineRecoveryCommand`) remain in the host baseline until their core SPIs are decoupled, preventing runtime regressions.
5. **Automated Governance**: `tests/architecture-governance.test.mjs` and `scripts/module-boundaries-smoke.py` enforce zero leakage of isolated plugin tables back into `B52__platform_initialization.sql` and 100% ownership coverage in `backend/src/main/resources/db/module-ownership.json`.
