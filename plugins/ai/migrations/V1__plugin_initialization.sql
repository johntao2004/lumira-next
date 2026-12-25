-- Final-state initialization for ai plugin.
-- Extracted from host B52 baseline for plugin schema isolation.

CREATE TABLE IF NOT EXISTS public.platform_ai_conversation_share (
    id uuid NOT NULL,
    token_hash character varying(64) NOT NULL,
    title character varying(200) NOT NULL,
    messages jsonb NOT NULL,
    created_by character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_ai_conversation_share_token_hash_check CHECK (((token_hash)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT platform_ai_conversation_share_title_check CHECK (((length(btrim((title)::text)) >= 1) AND (length(btrim((title)::text)) <= 200))),
    CONSTRAINT platform_ai_conversation_share_messages_check CHECK ((CASE WHEN (jsonb_typeof(messages) = 'array'::text) THEN ((jsonb_array_length(messages) >= 1) AND (jsonb_array_length(messages) <= 200)) ELSE false END))
);

CREATE TABLE IF NOT EXISTS public.platform_ai_pending_action (
    id uuid NOT NULL,
    actor character varying(100) NOT NULL,
    kind character varying(32) NOT NULL,
    user_id uuid,
    version bigint DEFAULT 0 NOT NULL,
    username character varying(100),
    display_name character varying(200),
    enabled boolean,
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    target_username character varying(100),
    target_display_name character varying(200),
    target_enabled boolean,
    CONSTRAINT platform_ai_pending_action_kind_check CHECK (((kind)::text = ANY (ARRAY[('CREATE_USER'::character varying)::text, ('UPDATE_USER'::character varying)::text, ('DELETE_USER'::character varying)::text]))),
    CONSTRAINT platform_ai_pending_action_target_snapshot_check CHECK ((((target_username IS NULL) AND (target_display_name IS NULL) AND (target_enabled IS NULL)) OR ((target_username IS NOT NULL) AND (target_display_name IS NOT NULL) AND (target_enabled IS NOT NULL)))),
    CONSTRAINT platform_ai_pending_action_version_check CHECK ((version >= 0))
);

CREATE TABLE IF NOT EXISTS public.platform_ai_provider (
    id uuid NOT NULL,
    name character varying(120) NOT NULL,
    provider_kind character varying(32) NOT NULL,
    base_url character varying(512) NOT NULL,
    model_name character varying(256) NOT NULL,
    capability_codes jsonb DEFAULT '[]'::jsonb NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    version bigint DEFAULT 1 NOT NULL,
    created_by character varying(100) NOT NULL,
    updated_by character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_ai_provider_capabilities_ck CHECK ((jsonb_typeof(capability_codes) = 'array'::text)),
    CONSTRAINT platform_ai_provider_kind_ck CHECK (((provider_kind)::text = ANY ((ARRAY['OLLAMA'::character varying, 'LM_STUDIO'::character varying, 'OPENAI'::character varying, 'DEEPSEEK'::character varying, 'QWEN'::character varying, 'ZHIPU'::character varying, 'SILICONFLOW'::character varying, 'OPENROUTER'::character varying, 'MOONSHOT'::character varying, 'CUSTOM_OPENAI'::character varying, 'TYPESAFE_JEV'::character varying])::text[]))),
    CONSTRAINT platform_ai_provider_model_ck CHECK (((length(btrim((model_name)::text)) >= 1) AND (length(btrim((model_name)::text)) <= 256))),
    CONSTRAINT platform_ai_provider_name_ck CHECK (((length(btrim((name)::text)) >= 1) AND (length(btrim((name)::text)) <= 120))),
    CONSTRAINT platform_ai_provider_version_ck CHECK ((version > 0))
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_ai_conversation_share_pkey') THEN
    ALTER TABLE ONLY public.platform_ai_conversation_share
    ADD CONSTRAINT platform_ai_conversation_share_pkey PRIMARY KEY (id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_ai_conversation_share_token_hash_key') THEN
    ALTER TABLE ONLY public.platform_ai_conversation_share
    ADD CONSTRAINT platform_ai_conversation_share_token_hash_key UNIQUE (token_hash);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_ai_pending_action_pkey') THEN
    ALTER TABLE ONLY public.platform_ai_pending_action
    ADD CONSTRAINT platform_ai_pending_action_pkey PRIMARY KEY (id);
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'platform_ai_provider_pkey') THEN
    ALTER TABLE ONLY public.platform_ai_provider
    ADD CONSTRAINT platform_ai_provider_pkey PRIMARY KEY (id);
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS platform_ai_pending_action_expiry_idx ON public.platform_ai_pending_action USING btree (expires_at);

CREATE INDEX IF NOT EXISTS platform_ai_provider_enabled_idx ON public.platform_ai_provider USING btree (enabled, provider_kind, name);
