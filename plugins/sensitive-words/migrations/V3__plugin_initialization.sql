-- Plugin-owned tables, revision trigger & seeds (isolated from host B52 baseline).
CREATE OR REPLACE FUNCTION public.platform_bump_sensitive_word_revision() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE public.platform_sensitive_word_revision
       SET revision = revision + 1
     WHERE singleton = true;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TABLE IF NOT EXISTS public.platform_content_policy_hit (
    id uuid NOT NULL,
    actor character varying(100) NOT NULL,
    source character varying(300) NOT NULL,
    action character varying(16) NOT NULL,
    match_count integer NOT NULL,
    role_ids uuid[] DEFAULT '{}'::uuid[] NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT platform_content_policy_hit_action_check CHECK (((action)::text = ANY ((ARRAY['BLOCK'::character varying, 'LOG_ONLY'::character varying])::text[]))),
    CONSTRAINT platform_content_policy_hit_match_count_check CHECK ((match_count > 0))
);

COMMENT ON TABLE public.platform_content_policy_hit IS 'Moderation metadata only; never stores submitted text or credentials';

CREATE TABLE IF NOT EXISTS public.platform_sensitive_role_policy (
    role_id uuid NOT NULL,
    mode character varying(16) NOT NULL,
    version bigint DEFAULT 1 NOT NULL,
    updated_by character varying(100) NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT platform_sensitive_role_policy_mode_check CHECK (((mode)::text = ANY ((ARRAY['ON'::character varying, 'OFF'::character varying])::text[]))),
    CONSTRAINT platform_sensitive_role_policy_version_check CHECK ((version > 0))
);

COMMENT ON TABLE public.platform_sensitive_role_policy IS 'Role control switch over shared word dictionary; missing row defaults ON';

CREATE TABLE IF NOT EXISTS public.platform_sensitive_word (
    id uuid NOT NULL,
    word character varying(128) NOT NULL,
    normalized_word character varying(128) NOT NULL,
    category character varying(64) DEFAULT 'DEFAULT'::character varying NOT NULL,
    severity character varying(16) DEFAULT 'MEDIUM'::character varying NOT NULL,
    action character varying(16) DEFAULT 'BLOCK'::character varying NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    deleted boolean DEFAULT false NOT NULL,
    version bigint DEFAULT 1 NOT NULL,
    created_by character varying(100) NOT NULL,
    updated_by character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_sensitive_word_action_check CHECK (((action)::text = ANY (ARRAY[('BLOCK'::character varying)::text, ('LOG_ONLY'::character varying)::text]))),
    CONSTRAINT platform_sensitive_word_category_check CHECK ((length(TRIM(BOTH FROM category)) > 0)),
    CONSTRAINT platform_sensitive_word_created_by_check CHECK ((length(TRIM(BOTH FROM created_by)) > 0)),
    CONSTRAINT platform_sensitive_word_normalized_word_check CHECK ((length(TRIM(BOTH FROM normalized_word)) > 0)),
    CONSTRAINT platform_sensitive_word_severity_check CHECK (((severity)::text = ANY (ARRAY[('LOW'::character varying)::text, ('MEDIUM'::character varying)::text, ('HIGH'::character varying)::text, ('CRITICAL'::character varying)::text]))),
    CONSTRAINT platform_sensitive_word_updated_by_check CHECK ((length(TRIM(BOTH FROM updated_by)) > 0)),
    CONSTRAINT platform_sensitive_word_version_check CHECK ((version > 0)),
    CONSTRAINT platform_sensitive_word_word_check CHECK ((length(TRIM(BOTH FROM word)) > 0))
);

CREATE TABLE IF NOT EXISTS public.platform_sensitive_word_revision (
    singleton boolean NOT NULL,
    revision bigint DEFAULT 0 NOT NULL,
    CONSTRAINT platform_sensitive_word_revision_singleton_check CHECK (singleton),
    CONSTRAINT platform_sensitive_word_revision_value_check CHECK ((revision >= 0))
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_content_policy_hit_pkey') THEN
    ALTER TABLE ONLY public.platform_content_policy_hit
    ADD CONSTRAINT platform_content_policy_hit_pkey PRIMARY KEY (id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_sensitive_role_policy_pkey') THEN
    ALTER TABLE ONLY public.platform_sensitive_role_policy
    ADD CONSTRAINT platform_sensitive_role_policy_pkey PRIMARY KEY (role_id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_sensitive_word_pkey') THEN
    ALTER TABLE ONLY public.platform_sensitive_word
    ADD CONSTRAINT platform_sensitive_word_pkey PRIMARY KEY (id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_sensitive_word_revision_pkey') THEN
    ALTER TABLE ONLY public.platform_sensitive_word_revision
    ADD CONSTRAINT platform_sensitive_word_revision_pkey PRIMARY KEY (singleton);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_sensitive_role_policy_role_id_fkey') THEN
    ALTER TABLE ONLY public.platform_sensitive_role_policy
    ADD CONSTRAINT platform_sensitive_role_policy_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_role(id) ON DELETE CASCADE;
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS platform_content_policy_hit_recent ON public.platform_content_policy_hit USING btree (created_at DESC, id);

CREATE INDEX IF NOT EXISTS platform_sensitive_word_category_recent ON public.platform_sensitive_word USING btree (category, updated_at DESC, id) WHERE (deleted = false);

CREATE INDEX IF NOT EXISTS platform_sensitive_word_enabled_idx ON public.platform_sensitive_word USING btree (enabled, deleted, updated_at DESC, id);

CREATE UNIQUE INDEX IF NOT EXISTS platform_sensitive_word_normalized_uq ON public.platform_sensitive_word USING btree (normalized_word) WHERE (deleted = false);

DROP TRIGGER IF EXISTS platform_sensitive_word_revision_trigger ON public.platform_sensitive_word;
CREATE TRIGGER platform_sensitive_word_revision_trigger AFTER INSERT OR DELETE OR UPDATE ON public.platform_sensitive_word FOR EACH ROW EXECUTE FUNCTION public.platform_bump_sensitive_word_revision();

DROP TRIGGER IF EXISTS platform_sensitive_word_revision_truncate_trigger ON public.platform_sensitive_word;
CREATE TRIGGER platform_sensitive_word_revision_truncate_trigger AFTER TRUNCATE ON public.platform_sensitive_word FOR EACH STATEMENT EXECUTE FUNCTION public.platform_bump_sensitive_word_revision();

INSERT INTO public.platform_sensitive_word_revision VALUES (true, 0) ON CONFLICT DO NOTHING;

-- Final-state initialization for sensitive-words on the platform B52 host.
-- Existing completed installations validate published history without replaying this SQL.

-- The old aggregate is distinct from current operation codes. Preserve its scope while keeping
-- page access independent for grants that already target a single current operation.
WITH permission_map(source, target) AS (
    VALUES
        ('platform:sensitive-words:write', 'platform:sensitive-words:access'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:create'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:update'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:delete'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:policy-update')
)
INSERT INTO platform_role_authority(role_id, authority)
SELECT DISTINCT existing.role_id, mapping.target
  FROM platform_role_authority existing
  JOIN permission_map mapping ON mapping.source = existing.authority
ON CONFLICT DO NOTHING;

WITH permission_map(source, target) AS (
    VALUES
        ('platform:sensitive-words:write', 'platform:sensitive-words:access'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:create'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:update'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:delete'),
        ('platform:sensitive-words:write', 'platform:sensitive-words:policy-update')
)
INSERT INTO platform_authority(user_id, authority)
SELECT DISTINCT existing.user_id, mapping.target
  FROM platform_authority existing
  JOIN permission_map mapping ON mapping.source = existing.authority
ON CONFLICT DO NOTHING;

DO $$
BEGIN
    IF to_regprocedure('public.platform_normalize_legacy_permission_projections()') IS NULL THEN
        RAISE EXCEPTION 'sensitive-words permission finalization requires platform migration V51';
    END IF;

    INSERT INTO platform_permission_retired_authority(authority)
    VALUES ('platform:sensitive-words:write')
    ON CONFLICT DO NOTHING;

    PERFORM public.platform_normalize_legacy_permission_projections();
END
$$;
