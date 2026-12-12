-- CivicReady | 001 - Core database
-- Target: a CLEAN local PostgreSQL database (for example, managed with pgAdmin).
-- This file contains portable application tables and does not depend on Supabase.
--
-- Run this file once against a new/empty CivicReady database.
-- Do not blindly rerun it after a successful installation.
--
-- Local identity note:
-- app_users is a temporary local-development identity table. It contains NO passwords
-- and is NOT an authentication system. When moving to Supabase, run 002 after
-- creating/importing matching Supabase Auth users.

BEGIN;

-- UUID generation is built into supported modern PostgreSQL versions.
-- No Supabase auth schema, auth.uid(), or Supabase extensions are required here.

CREATE TYPE opportunity_type AS ENUM (
    'scholarship', 'internship', 'grant', 'competition',
    'fellowship', 'job', 'other'
);

CREATE TYPE opportunity_status AS ENUM (
    'draft', 'under_review', 'published', 'archived'
);

CREATE TYPE verification_status AS ENUM (
    'unverified', 'pending_review', 'verified',
    'rejected', 'needs_reverification'
);

CREATE TYPE requirement_kind AS ENUM (
    'document', 'personal_information', 'eligibility_condition', 'other'
);

CREATE TYPE application_status AS ENUM (
    'interested', 'preparing', 'ready', 'submitted', 'withdrawn', 'closed'
);

CREATE TYPE requirement_check_status AS ENUM (
    'not_checked', 'satisfied', 'missing', 'needs_review', 'not_applicable'
);

-- ---------------------------------------------------------------------------
-- 1. Organisations and opportunity catalogue
-- ---------------------------------------------------------------------------

CREATE TABLE organizations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    description TEXT,
    website_url TEXT,
    country_code CHAR(2),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT organizations_name_not_blank CHECK (LENGTH(TRIM(name)) > 0),
    CONSTRAINT organizations_website_url_http CHECK (
        website_url IS NULL OR website_url ~* '^https?://'
    )
);

CREATE TABLE categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL UNIQUE,
    slug TEXT NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT categories_name_not_blank CHECK (LENGTH(TRIM(name)) > 0),
    CONSTRAINT categories_slug_not_blank CHECK (LENGTH(TRIM(slug)) > 0)
);

CREATE TABLE opportunities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL
        REFERENCES organizations(id) ON DELETE RESTRICT,
    title TEXT NOT NULL,
    summary TEXT,
    description TEXT,
    opportunity_type opportunity_type NOT NULL DEFAULT 'other',
    country_code CHAR(2),
    official_application_url TEXT,
    status opportunity_status NOT NULL DEFAULT 'draft',
    verification_status verification_status NOT NULL DEFAULT 'unverified',
    verified_at TIMESTAMPTZ,
    last_verified_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT opportunities_title_not_blank CHECK (LENGTH(TRIM(title)) > 0),
    CONSTRAINT opportunities_url_http CHECK (
        official_application_url IS NULL
        OR official_application_url ~* '^https?://'
    ),
    CONSTRAINT verified_opportunity_has_timestamp CHECK (
        verification_status <> 'verified' OR verified_at IS NOT NULL
    )
);

-- Many-to-many: an opportunity can have multiple categories and a category
-- can contain multiple opportunities. This is the junction table.
CREATE TABLE opportunity_categories (
    opportunity_id UUID NOT NULL
        REFERENCES opportunities(id) ON DELETE CASCADE,
    category_id UUID NOT NULL
        REFERENCES categories(id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (opportunity_id, category_id)
);

-- One opportunity can have several application rounds/intakes.
CREATE TABLE application_cycles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    opportunity_id UUID NOT NULL
        REFERENCES opportunities(id) ON DELETE CASCADE,
    cycle_name TEXT NOT NULL,
    opens_at TIMESTAMPTZ,
    deadline_at TIMESTAMPTZ,
    cycle_status TEXT NOT NULL DEFAULT 'upcoming',
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT application_cycles_name_not_blank CHECK (LENGTH(TRIM(cycle_name)) > 0),
    CONSTRAINT application_cycles_date_order CHECK (
        opens_at IS NULL OR deadline_at IS NULL OR opens_at <= deadline_at
    ),
    CONSTRAINT application_cycles_status_valid CHECK (
        cycle_status IN ('upcoming', 'open', 'closed', 'unknown')
    ),
    CONSTRAINT application_cycle_name_per_opportunity UNIQUE (opportunity_id, cycle_name),
    CONSTRAINT application_cycle_id_opportunity_unique UNIQUE (id, opportunity_id)
);

-- ---------------------------------------------------------------------------
-- 2. Source records and evidence links
-- ---------------------------------------------------------------------------

-- Keep this table limited to information safe to show publicly.
-- Internal reviewer notes/audit details should be stored separately later.
CREATE TABLE sources (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    url TEXT NOT NULL UNIQUE,
    title TEXT,
    source_type TEXT NOT NULL DEFAULT 'official_website',
    verification_status verification_status NOT NULL DEFAULT 'unverified',
    checked_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT sources_url_http CHECK (url ~* '^https?://'),
    CONSTRAINT sources_type_valid CHECK (
        source_type IN ('official_website', 'official_document', 'other')
    )
);

CREATE TABLE opportunity_sources (
    opportunity_id UUID NOT NULL
        REFERENCES opportunities(id) ON DELETE CASCADE,
    source_id UUID NOT NULL
        REFERENCES sources(id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (opportunity_id, source_id)
);

-- ---------------------------------------------------------------------------
-- 3. Requirements and eligibility
-- ---------------------------------------------------------------------------

CREATE TABLE requirements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    opportunity_id UUID NOT NULL
        REFERENCES opportunities(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT,
    requirement_kind requirement_kind NOT NULL DEFAULT 'other',
    is_mandatory BOOLEAN NOT NULL DEFAULT TRUE,
    -- Store structured, version-controlled validation rules here.
    -- Do not treat arbitrary AI output as an authoritative rule.
    validation_rule JSONB NOT NULL DEFAULT '{}'::JSONB,
    display_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT requirements_title_not_blank CHECK (LENGTH(TRIM(title)) > 0),
    CONSTRAINT requirements_order_nonnegative CHECK (display_order >= 0),
    CONSTRAINT requirement_id_opportunity_unique UNIQUE (id, opportunity_id)
);

CREATE TABLE requirement_sources (
    requirement_id UUID NOT NULL
        REFERENCES requirements(id) ON DELETE CASCADE,
    source_id UUID NOT NULL
        REFERENCES sources(id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (requirement_id, source_id)
);

CREATE TABLE eligibility_criteria (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    opportunity_id UUID NOT NULL
        REFERENCES opportunities(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT,
    validation_rule JSONB NOT NULL DEFAULT '{}'::JSONB,
    is_mandatory BOOLEAN NOT NULL DEFAULT TRUE,
    display_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT eligibility_title_not_blank CHECK (LENGTH(TRIM(title)) > 0),
    CONSTRAINT eligibility_order_nonnegative CHECK (display_order >= 0)
);

-- ---------------------------------------------------------------------------
-- 4. Local-development identity and user progress
-- ---------------------------------------------------------------------------

-- Temporary local identity placeholder only.
-- Do not add password/password_hash columns here.
-- In the hosted app, Supabase Auth replaces this table.
CREATE TABLE app_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    display_name TEXT,
    country_code CHAR(2),
    education_level TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE user_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL
        REFERENCES app_users(id) ON DELETE CASCADE,
    application_cycle_id UUID NOT NULL
        REFERENCES application_cycles(id) ON DELETE RESTRICT,
    status application_status NOT NULL DEFAULT 'interested',
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    submitted_at TIMESTAMPTZ,
    private_notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT one_user_application_per_cycle UNIQUE (user_id, application_cycle_id),
    CONSTRAINT submitted_application_has_timestamp CHECK (
        status <> 'submitted' OR submitted_at IS NOT NULL
    ),
    CONSTRAINT user_application_id_user_unique UNIQUE (id, user_id)
);

CREATE TABLE user_requirement_checks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_application_id UUID NOT NULL
        REFERENCES user_applications(id) ON DELETE CASCADE,
    requirement_id UUID NOT NULL
        REFERENCES requirements(id) ON DELETE RESTRICT,
    status requirement_check_status NOT NULL DEFAULT 'not_checked',
    user_response JSONB NOT NULL DEFAULT '{}'::JSONB,
    checked_at TIMESTAMPTZ,
    user_note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT one_check_per_requirement_per_application
        UNIQUE (user_application_id, requirement_id)
);

CREATE TABLE readiness_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_application_id UUID NOT NULL
        REFERENCES user_applications(id) ON DELETE CASCADE,
    overall_status TEXT NOT NULL DEFAULT 'incomplete',
    score NUMERIC(5,2),
    findings JSONB NOT NULL DEFAULT '[]'::JSONB,
    generated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT readiness_status_valid CHECK (
        overall_status IN ('incomplete', 'needs_attention', 'ready_for_review')
    ),
    CONSTRAINT readiness_score_range CHECK (
        score IS NULL OR (score >= 0 AND score <= 100)
    )
);

-- ---------------------------------------------------------------------------
-- 5. updated_at trigger function and triggers
-- ---------------------------------------------------------------------------

CREATE FUNCTION set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER organizations_set_updated_at
BEFORE UPDATE ON organizations
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER categories_set_updated_at
BEFORE UPDATE ON categories
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER opportunities_set_updated_at
BEFORE UPDATE ON opportunities
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER application_cycles_set_updated_at
BEFORE UPDATE ON application_cycles
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER requirements_set_updated_at
BEFORE UPDATE ON requirements
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER eligibility_criteria_set_updated_at
BEFORE UPDATE ON eligibility_criteria
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER app_users_set_updated_at
BEFORE UPDATE ON app_users
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER user_applications_set_updated_at
BEFORE UPDATE ON user_applications
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TRIGGER user_requirement_checks_set_updated_at
BEFORE UPDATE ON user_requirement_checks
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------------------
-- 6. Indexes for common joins and filters
-- ---------------------------------------------------------------------------

CREATE INDEX idx_opportunities_organization
    ON opportunities(organization_id);

CREATE INDEX idx_opportunities_status_verification
    ON opportunities(status, verification_status);

CREATE INDEX idx_opportunities_type
    ON opportunities(opportunity_type);

CREATE INDEX idx_opportunities_country
    ON opportunities(country_code);

CREATE INDEX idx_opportunity_categories_category
    ON opportunity_categories(category_id);

CREATE INDEX idx_application_cycles_opportunity
    ON application_cycles(opportunity_id);

CREATE INDEX idx_application_cycles_deadline
    ON application_cycles(deadline_at);

CREATE INDEX idx_requirements_opportunity
    ON requirements(opportunity_id);

CREATE INDEX idx_requirement_sources_source
    ON requirement_sources(source_id);

CREATE INDEX idx_opportunity_sources_source
    ON opportunity_sources(source_id);

CREATE INDEX idx_eligibility_criteria_opportunity
    ON eligibility_criteria(opportunity_id);

CREATE INDEX idx_user_applications_user
    ON user_applications(user_id);

CREATE INDEX idx_user_applications_cycle
    ON user_applications(application_cycle_id);

CREATE INDEX idx_user_requirement_checks_application
    ON user_requirement_checks(user_application_id);

CREATE INDEX idx_user_requirement_checks_requirement
    ON user_requirement_checks(requirement_id);

CREATE INDEX idx_readiness_reports_application_generated
    ON readiness_reports(user_application_id, generated_at DESC);

COMMIT;

-- Quick inspection after execution:
-- SELECT table_name FROM information_schema.tables
-- WHERE table_schema = 'public' ORDER BY table_name;
