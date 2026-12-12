-- CivicReady | 002 - Supabase Auth and Row Level Security
-- Target: Supabase SQL Editor, after 001 has been applied to the Supabase project.
--
-- This script is Supabase-specific: it uses auth.users and auth.uid().
-- Run it only in a Supabase project, not in ordinary local PostgreSQL.
--
-- Fresh-cloud migration:
-- The local app_users table is a development placeholder. This script replaces it
-- with profiles linked to Supabase Auth. If you have existing local user data,
-- migrate/map those users to Supabase Auth IDs before dropping app_users.
--
-- Run once after the core schema has been created in Supabase.

BEGIN;

-- Supabase Auth owns credentials and passwords. This table stores profile data only.
CREATE TABLE profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    display_name TEXT,
    country_code CHAR(2),
    education_level TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Remove the local-only FK and placeholder table, then point application ownership
-- directly at Supabase Auth user IDs.
ALTER TABLE user_applications
    DROP CONSTRAINT user_applications_user_id_fkey;

ALTER TABLE user_applications
    ADD CONSTRAINT user_applications_user_id_fkey
    FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

DROP TRIGGER app_users_set_updated_at ON app_users;
DROP TABLE app_users;

-- Trigger for profile updated_at.
CREATE TRIGGER profiles_set_updated_at
BEFORE UPDATE ON profiles
FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Enable RLS on every public application table.
ALTER TABLE organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE opportunities ENABLE ROW LEVEL SECURITY;
ALTER TABLE opportunity_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE application_cycles ENABLE ROW LEVEL SECURITY;
ALTER TABLE sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE opportunity_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE requirements ENABLE ROW LEVEL SECURITY;
ALTER TABLE requirement_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE eligibility_criteria ENABLE ROW LEVEL SECURITY;
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_requirement_checks ENABLE ROW LEVEL SECURITY;
ALTER TABLE readiness_reports ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- Public catalogue read policies
-- Only published AND verified opportunities are visible to app users.
-- Catalogue writes are intentionally reserved for a trusted backend/admin process.
-- ---------------------------------------------------------------------------

CREATE POLICY org_read_visible
ON organizations FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1
        FROM opportunities o
        WHERE o.organization_id = organizations.id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY category_read
ON categories FOR SELECT TO anon, authenticated
USING (TRUE);

CREATE POLICY opportunity_read_verified
ON opportunities FOR SELECT TO anon, authenticated
USING (
    status = 'published'
    AND verification_status = 'verified'
);

CREATE POLICY opp_category_read
ON opportunity_categories FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1 FROM opportunities o
        WHERE o.id = opportunity_categories.opportunity_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY cycle_read_verified
ON application_cycles FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1 FROM opportunities o
        WHERE o.id = application_cycles.opportunity_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY source_read_verified
ON sources FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1
        FROM opportunity_sources os
        JOIN opportunities o ON o.id = os.opportunity_id
        WHERE os.source_id = sources.id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
    OR EXISTS (
        SELECT 1
        FROM requirement_sources rs
        JOIN requirements r ON r.id = rs.requirement_id
        JOIN opportunities o ON o.id = r.opportunity_id
        WHERE rs.source_id = sources.id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY opp_source_read
ON opportunity_sources FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1 FROM opportunities o
        WHERE o.id = opportunity_sources.opportunity_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY requirement_read_verified
ON requirements FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1 FROM opportunities o
        WHERE o.id = requirements.opportunity_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY req_source_read
ON requirement_sources FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1
        FROM requirements r
        JOIN opportunities o ON o.id = r.opportunity_id
        WHERE r.id = requirement_sources.requirement_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

CREATE POLICY eligibility_read_verified
ON eligibility_criteria FOR SELECT TO anon, authenticated
USING (
    EXISTS (
        SELECT 1 FROM opportunities o
        WHERE o.id = eligibility_criteria.opportunity_id
          AND o.status = 'published'
          AND o.verification_status = 'verified'
    )
);

-- ---------------------------------------------------------------------------
-- Profile policies
-- ---------------------------------------------------------------------------

CREATE POLICY profile_select_own
ON profiles FOR SELECT TO authenticated
USING (id = (SELECT auth.uid()));

CREATE POLICY profile_insert_own
ON profiles FOR INSERT TO authenticated
WITH CHECK (id = (SELECT auth.uid()));

CREATE POLICY profile_update_own
ON profiles FOR UPDATE TO authenticated
USING (id = (SELECT auth.uid()))
WITH CHECK (id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- User application policies
-- ---------------------------------------------------------------------------

CREATE POLICY application_select_own
ON user_applications FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY application_insert_own
ON user_applications FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));

CREATE POLICY application_update_own
ON user_applications FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));

CREATE POLICY application_delete_own
ON user_applications FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

-- ---------------------------------------------------------------------------
-- Requirement-check policies
-- The requirement must belong to the same opportunity as the selected cycle.
-- This prevents a user attaching an unrelated opportunity's requirement.
-- ---------------------------------------------------------------------------

CREATE POLICY check_select_own
ON user_requirement_checks FOR SELECT TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM user_applications ua
        JOIN application_cycles ac ON ac.id = ua.application_cycle_id
        JOIN requirements r ON r.id = user_requirement_checks.requirement_id
        WHERE ua.id = user_requirement_checks.user_application_id
          AND ua.user_id = (SELECT auth.uid())
          AND r.opportunity_id = ac.opportunity_id
    )
);

CREATE POLICY check_insert_own
ON user_requirement_checks FOR INSERT TO authenticated
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM user_applications ua
        JOIN application_cycles ac ON ac.id = ua.application_cycle_id
        JOIN requirements r ON r.id = user_requirement_checks.requirement_id
        WHERE ua.id = user_requirement_checks.user_application_id
          AND ua.user_id = (SELECT auth.uid())
          AND r.opportunity_id = ac.opportunity_id
    )
);

CREATE POLICY check_update_own
ON user_requirement_checks FOR UPDATE TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM user_applications ua
        JOIN application_cycles ac ON ac.id = ua.application_cycle_id
        JOIN requirements r ON r.id = user_requirement_checks.requirement_id
        WHERE ua.id = user_requirement_checks.user_application_id
          AND ua.user_id = (SELECT auth.uid())
          AND r.opportunity_id = ac.opportunity_id
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM user_applications ua
        JOIN application_cycles ac ON ac.id = ua.application_cycle_id
        JOIN requirements r ON r.id = user_requirement_checks.requirement_id
        WHERE ua.id = user_requirement_checks.user_application_id
          AND ua.user_id = (SELECT auth.uid())
          AND r.opportunity_id = ac.opportunity_id
    )
);

CREATE POLICY check_delete_own
ON user_requirement_checks FOR DELETE TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM user_applications ua
        JOIN application_cycles ac ON ac.id = ua.application_cycle_id
        JOIN requirements r ON r.id = user_requirement_checks.requirement_id
        WHERE ua.id = user_requirement_checks.user_application_id
          AND ua.user_id = (SELECT auth.uid())
          AND r.opportunity_id = ac.opportunity_id
    )
);

-- ---------------------------------------------------------------------------
-- Readiness report policies
-- Reports are user-owned. The backend should calculate and insert them.
-- Users can read their own reports; no client-side update/delete policy is added.
-- ---------------------------------------------------------------------------

CREATE POLICY report_select_own
ON readiness_reports FOR SELECT TO authenticated
USING (
    EXISTS (
        SELECT 1 FROM user_applications ua
        WHERE ua.id = readiness_reports.user_application_id
          AND ua.user_id = (SELECT auth.uid())
    )
);

CREATE POLICY report_insert_own
ON readiness_reports FOR INSERT TO authenticated
WITH CHECK (
    EXISTS (
        SELECT 1 FROM user_applications ua
        WHERE ua.id = readiness_reports.user_application_id
          AND ua.user_id = (SELECT auth.uid())
    )
);

-- Explicit grants: RLS filters rows, while grants determine which operations
-- each database role is allowed to attempt.
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT ON
    organizations,
    categories,
    opportunities,
    opportunity_categories,
    application_cycles,
    sources,
    opportunity_sources,
    requirements,
    requirement_sources,
    eligibility_criteria
TO anon, authenticated;

GRANT SELECT, INSERT, UPDATE ON profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON user_applications TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON user_requirement_checks TO authenticated;
GRANT SELECT, INSERT ON readiness_reports TO authenticated;

COMMIT;

-- Security/operations reminders:
-- 1. Never expose the Supabase service_role key in frontend code.
-- 2. The trusted backend/admin workflow must create/update catalogue records.
-- 3. Test RLS with anon and two separate authenticated test accounts.
-- 4. For a real data migration, map local app_users IDs to Supabase Auth user IDs
--    before replacing the local identity table.
