-- =====================================================
-- Lock what the app can change on gigs, profiles.role and companies.
-- Run after gig_delete_rule.sql.
--
-- Requests from the app run as anon/authenticated. The gig functions
-- (accept_applicant, new_application, release_gig_spot, ...) run as the
-- table owner, so they skip these checks and keep the counters right.
-- =====================================================

-- 1. Gigs -------------------------------------------------------------

CREATE OR REPLACE FUNCTION guard_gig_changes()
RETURNS trigger AS $$
DECLARE
  has_applicants boolean;
  has_winner boolean;
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN NEW;
  END IF;

  -- New gigs always start empty with 3 spots
  IF TG_OP = 'INSERT' THEN
    NEW.max_applicants := 3;
    NEW.accepted_count := 0;
    NEW.applicant_count := 0;
    NEW.published_at := NULL;
    IF NEW.status NOT IN ('draft', 'published') THEN
      NEW.status := 'draft';
    END IF;
    RETURN NEW;
  END IF;

  -- Counters, spots and ownership are never set by the app
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.company_id IS DISTINCT FROM OLD.company_id
     OR NEW.max_applicants IS DISTINCT FROM OLD.max_applicants
     OR NEW.accepted_count IS DISTINCT FROM OLD.accepted_count
     OR NEW.applicant_count IS DISTINCT FROM OLD.applicant_count
     OR NEW.published_at IS DISTINCT FROM OLD.published_at
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.slug IS DISTINCT FROM OLD.slug
  THEN
    RAISE EXCEPTION 'field_locked' USING ERRCODE = 'P0001';
  END IF;

  has_applicants := EXISTS (SELECT 1 FROM submissions s WHERE s.gig_id = OLD.id);
  has_winner := EXISTS (SELECT 1 FROM submissions s WHERE s.gig_id = OLD.id AND s.status = 'selected');

  -- Once anyone applied, the reward is fixed and the deadline can only move later
  IF has_applicants THEN
    IF NEW.reward_type IS DISTINCT FROM OLD.reward_type
       OR NEW.reward_amount IS DISTINCT FROM OLD.reward_amount
    THEN
      RAISE EXCEPTION 'reward_locked' USING ERRCODE = 'P0001';
    END IF;
    IF OLD.deadline IS NOT NULL AND (NEW.deadline IS NULL OR NEW.deadline < OLD.deadline) THEN
      RAISE EXCEPTION 'deadline_only_later' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- Allowed status moves
  IF NEW.status IS DISTINCT FROM OLD.status AND NOT (
       (OLD.status = 'draft' AND NEW.status = 'published')
    OR (OLD.status = 'published' AND NEW.status = 'closed')
    OR (OLD.status = 'published' AND NEW.status = 'draft' AND NOT has_applicants)
    -- Reopen only with a free spot, before the deadline, and no winner yet
    OR (OLD.status = 'closed' AND NEW.status = 'published'
        AND OLD.accepted_count < OLD.max_applicants
        AND (NEW.deadline IS NULL OR NEW.deadline > now())
        AND NOT has_winner)
  ) THEN
    RAISE EXCEPTION 'status_change_not_allowed' USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_guard_gig_changes ON gigs;
CREATE TRIGGER trg_guard_gig_changes
  BEFORE INSERT OR UPDATE ON gigs
  FOR EACH ROW EXECUTE FUNCTION guard_gig_changes();

-- The update policy also checks the row still belongs to the owner afterwards
DROP POLICY IF EXISTS "Owners update gigs" ON gigs;
CREATE POLICY "Owners update gigs" ON gigs
  FOR UPDATE TO authenticated
  USING (EXISTS (SELECT 1 FROM companies c WHERE c.id = gigs.company_id AND c.owner_id = auth.uid()))
  WITH CHECK (EXISTS (SELECT 1 FROM companies c WHERE c.id = gigs.company_id AND c.owner_id = auth.uid()));

-- 2. Role is set once, at onboarding ----------------------------------

CREATE OR REPLACE FUNCTION guard_profile_role()
RETURNS trigger AS $$
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN NEW;
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    IF OLD.role IS NOT NULL THEN
      RAISE EXCEPTION 'role_locked' USING ERRCODE = 'P0001';
    END IF;
    -- Onboarding creates the company first, then sets the role
    IF NEW.role = 'company'
       AND NOT EXISTS (SELECT 1 FROM companies c WHERE c.owner_id = NEW.id) THEN
      RAISE EXCEPTION 'company_missing' USING ERRCODE = 'P0001';
    END IF;
    IF NEW.role = 'student'
       AND EXISTS (SELECT 1 FROM companies c WHERE c.owner_id = NEW.id) THEN
      RAISE EXCEPTION 'has_company' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = public;

DROP TRIGGER IF EXISTS trg_guard_profile_role ON profiles;
CREATE TRIGGER trg_guard_profile_role
  BEFORE UPDATE ON profiles
  FOR EACH ROW EXECUTE FUNCTION guard_profile_role();

-- 3. Only accounts without a role yet, or businesses, can create a company

DROP POLICY IF EXISTS "Users create own company" ON companies;
CREATE POLICY "Users create own company" ON companies
  FOR INSERT TO authenticated
  WITH CHECK (
    owner_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM profiles p
      WHERE p.id = auth.uid() AND (p.role IS NULL OR p.role = 'company')
    )
  );

-- Owners can't hand their company to someone else
DROP POLICY IF EXISTS "Owners update own company" ON companies;
CREATE POLICY "Owners update own company" ON companies
  FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());

-- 4. Accounts that already switched ------------------------------------
-- Lists anyone whose role no longer matches (a student who owns a company,
-- or a business without one) so you can fix them by hand.
SELECT p.id, p.username, p.role,
       EXISTS (SELECT 1 FROM companies c WHERE c.owner_id = p.id) AS owns_company
FROM profiles p
WHERE (p.role = 'student' AND EXISTS (SELECT 1 FROM companies c WHERE c.owner_id = p.id))
   OR (p.role = 'company' AND NOT EXISTS (SELECT 1 FROM companies c WHERE c.owner_id = p.id));
