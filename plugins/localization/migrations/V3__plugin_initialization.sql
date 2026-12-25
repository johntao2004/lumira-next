-- Plugin-owned tables & built-in locale seeds (isolated from host B52 baseline).
CREATE TABLE IF NOT EXISTS public.platform_localization_entry (
    id uuid NOT NULL,
    message_key character varying(200) NOT NULL,
    namespace character varying(80) DEFAULT 'platform'::character varying NOT NULL,
    default_message character varying(2000) NOT NULL,
    translations jsonb DEFAULT '{}'::jsonb NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    deleted boolean DEFAULT false NOT NULL,
    version bigint DEFAULT 1 NOT NULL,
    created_by character varying(100) NOT NULL,
    updated_by character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_localization_entry_created_by_check CHECK ((length(TRIM(BOTH FROM created_by)) > 0)),
    CONSTRAINT platform_localization_entry_default_message_check CHECK ((length(TRIM(BOTH FROM default_message)) > 0)),
    CONSTRAINT platform_localization_entry_message_key_check CHECK (((message_key)::text ~ '^[A-Za-z][A-Za-z0-9_.:-]{0,199}$'::text)),
    CONSTRAINT platform_localization_entry_namespace_check CHECK (((namespace)::text ~ '^[a-z][a-z0-9_.-]{0,79}$'::text)),
    CONSTRAINT platform_localization_entry_translations_check CHECK ((jsonb_typeof(translations) = 'object'::text)),
    CONSTRAINT platform_localization_entry_updated_by_check CHECK ((length(TRIM(BOTH FROM updated_by)) > 0)),
    CONSTRAINT platform_localization_entry_version_check CHECK ((version > 0))
);

CREATE TABLE IF NOT EXISTS public.platform_localization_locale (
    locale_code character varying(63) NOT NULL,
    display_name character varying(100) NOT NULL,
    source_locale character varying(63) NOT NULL,
    fallback_locale character varying(63) NOT NULL,
    built_in boolean DEFAULT false NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    version bigint DEFAULT 1 NOT NULL,
    created_by character varying(100) NOT NULL,
    updated_by character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_localization_locale_code_check CHECK (((locale_code)::text ~ '^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$'::text)),
    CONSTRAINT platform_localization_locale_created_by_check CHECK ((length(btrim((created_by)::text)) > 0)),
    CONSTRAINT platform_localization_locale_name_check CHECK (((length(btrim((display_name)::text)) >= 1) AND (length(btrim((display_name)::text)) <= 100))),
    CONSTRAINT platform_localization_locale_updated_by_check CHECK ((length(btrim((updated_by)::text)) > 0)),
    CONSTRAINT platform_localization_locale_version_check CHECK ((version > 0))
);

CREATE TABLE IF NOT EXISTS public.platform_localization_release (
    locale_code character varying(63) NOT NULL,
    release_version bigint DEFAULT 0 NOT NULL,
    published_by character varying(100) NOT NULL,
    published_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_localization_release_locale_code_check CHECK (((locale_code)::text ~ '^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$'::text)),
    CONSTRAINT platform_localization_release_published_by_check CHECK ((length(TRIM(BOTH FROM published_by)) > 0)),
    CONSTRAINT platform_localization_release_release_version_check CHECK ((release_version >= 0))
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_localization_entry_pkey') THEN
    ALTER TABLE ONLY public.platform_localization_entry
    ADD CONSTRAINT platform_localization_entry_pkey PRIMARY KEY (id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_localization_locale_pk') THEN
    ALTER TABLE ONLY public.platform_localization_locale
    ADD CONSTRAINT platform_localization_locale_pk PRIMARY KEY (locale_code);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_localization_release_pkey') THEN
    ALTER TABLE ONLY public.platform_localization_release
    ADD CONSTRAINT platform_localization_release_pkey PRIMARY KEY (locale_code);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_localization_locale_fallback_fk') THEN
    ALTER TABLE ONLY public.platform_localization_locale
    ADD CONSTRAINT platform_localization_locale_fallback_fk FOREIGN KEY (fallback_locale) REFERENCES public.platform_localization_locale(locale_code) DEFERRABLE INITIALLY DEFERRED;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_localization_locale_source_fk') THEN
    ALTER TABLE ONLY public.platform_localization_locale
    ADD CONSTRAINT platform_localization_locale_source_fk FOREIGN KEY (source_locale) REFERENCES public.platform_localization_locale(locale_code) DEFERRABLE INITIALLY DEFERRED;
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS platform_localization_entry_key_uq ON public.platform_localization_entry USING btree (message_key) WHERE (deleted = false);

CREATE INDEX IF NOT EXISTS platform_localization_entry_list_idx ON public.platform_localization_entry USING btree (namespace, enabled, deleted, updated_at DESC, id);

CREATE INDEX IF NOT EXISTS platform_localization_locale_list_idx ON public.platform_localization_locale USING btree (enabled, built_in, display_name, locale_code);

INSERT INTO public.platform_localization_locale VALUES ('zh-CN', '简体中文', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('zh-TW', '繁體中文', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('en', 'English', 'en', 'zh-CN', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('ja', '日本語', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('ko', '한국어', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('fr', 'Français', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('es', 'Español', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;
INSERT INTO public.platform_localization_locale VALUES ('de', 'Deutsch', 'en', 'en', true, true, 1, 'system', 'system', '2000-01-01 00:00:00+00', '2000-01-01 00:00:00+00') ON CONFLICT DO NOTHING;

-- Final-state initialization for localization on the platform B52 host.
-- Existing completed installations validate published history without replaying this SQL.

-- The old aggregate is distinct from current operation codes. Preserve its scope while keeping
-- page access independent for grants that already target a single current operation.
WITH permission_map(source, target) AS (
    VALUES
        ('platform:localization:write', 'platform:localization:access'),
        ('platform:localization:write', 'platform:localization:create'),
        ('platform:localization:write', 'platform:localization:update'),
        ('platform:localization:write', 'platform:localization:delete'),
        ('platform:localization:write', 'platform:localization:publish')
)
INSERT INTO platform_role_authority(role_id, authority)
SELECT DISTINCT existing.role_id, mapping.target
  FROM platform_role_authority existing
  JOIN permission_map mapping ON mapping.source = existing.authority
ON CONFLICT DO NOTHING;

WITH permission_map(source, target) AS (
    VALUES
        ('platform:localization:write', 'platform:localization:access'),
        ('platform:localization:write', 'platform:localization:create'),
        ('platform:localization:write', 'platform:localization:update'),
        ('platform:localization:write', 'platform:localization:delete'),
        ('platform:localization:write', 'platform:localization:publish')
)
INSERT INTO platform_authority(user_id, authority)
SELECT DISTINCT existing.user_id, mapping.target
  FROM platform_authority existing
  JOIN permission_map mapping ON mapping.source = existing.authority
ON CONFLICT DO NOTHING;

DO $$
BEGIN
    IF to_regprocedure('public.platform_normalize_legacy_permission_projections()') IS NULL THEN
        RAISE EXCEPTION 'localization permission finalization requires platform migration V51';
    END IF;

    INSERT INTO platform_permission_retired_authority(authority)
    VALUES ('platform:localization:write')
    ON CONFLICT DO NOTHING;

    PERFORM public.platform_normalize_legacy_permission_projections();
END
$$;
