# Independent Subsystem Starter (`independent-notes`)

This project is the canonical reference template for building **independent business systems** (such as Finance/ERP, CRM, OA, or industry SaaS modules) on top of `lumira-next` without coupling to host internals.

## Architectural Rules

1. **Public Contracts Only**: Depend exclusively on versioned artifacts from `framework/` (e.g., `com.lumira:platform-contracts:0.1.0-alpha.1`). Never depend on `platform-server`, `backend/target`, or repository-relative Maven parents (`<relativePath/>` stays empty).
2. **Isolated Data & Migrations**: Own a dedicated PostgreSQL schema or database and maintain independent Flyway migrations under `src/main/resources/db/migration/` (never touch the platform's `B52` baseline).
3. **Fail-Closed Security**: Enforce explicit authorization on every endpoint and require explicit runtime credentials at startup (see `NotesSecurity.java` and `NotesController.java`).
4. **Independent Deployment & Edge Integration**: Build and deploy as an independent container/service, then expose its API and frontend routes behind the shared gateway (`deploy/Caddyfile`) and register navigation links in the platform workspace.

## Quick Start for a New Business System

1. Copy `examples/independent-notes/` into a new repository (e.g., `lumira-finance` or `lumira-crm`).
2. Install local framework contracts once:
   ```bash
   ./backend/mvnw -f framework/pom.xml -DskipTests install
   ```
3. Run the subsystem's authorization and unit test suite:
   ```bash
   mvn -f pom.xml test
   ```
4. Rename the Maven coordinates, package root (`com.lumira.<domain>`), Flyway migrations, and `application.properties` database/port settings.
5. Add a route block in `deploy/Caddyfile` (or Kubernetes Ingress) and register the subsystem entry in the platform navigation console.
