-- =====================================================
-- Businesses can delete a gig only while nobody has applied to it.
-- Once any student has an application on the gig (any status), the gig
-- can only be closed, so applications, sent work and chat are kept.
-- Run after notifications_and_gig_limit.sql.
-- =====================================================

DROP POLICY IF EXISTS "Owners delete gigs" ON gigs;
CREATE POLICY "Owners delete gigs with no applicants" ON gigs
  FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM companies c WHERE c.id = gigs.company_id AND c.owner_id = auth.uid())
    AND NOT EXISTS (SELECT 1 FROM submissions s WHERE s.gig_id = gigs.id)
  );
