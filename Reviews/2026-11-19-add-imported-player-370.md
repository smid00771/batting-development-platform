# Add an unmatched imported player — .370

Selection Board → Review players previously only offered existing Playing List entries. For an imported player with no match, ask whether to add their named entry and show a direct Yes, add player action, alongside the existing-player chooser. Review a suggested existing match before offering creation. Keep creation limited to the club's existing selector/admin permissions.

The existing confirmation RPC creates the roster row and source link in one transaction under the club lock. It validates the saved completed club scorecard and fixture, expected imported name, duplicate names/identities and the original request receipt. A source-only placeholder can be confirmed in place. Never invent an account, claim an existing account, or change/publish selections when adding. Future imports reuse the existing remembered-source-name mechanism. Refresh the review count and Playing List immediately; keep uncertain saves locked to their original retry command.

The fictional delivered demo includes Casey Newcombe as an unmatched twelfth player. Its shared confirmation flow now supports adding as well as linking, with role checks and duplicate protection.

Validation: 71 UI, identity, delivered-demo, role and season-stats checks passed; four database test groups passed against PostgreSQL in PGlite. After applying the migration, a synthetic test through the authenticated public RPC passed on the existing Supabase project with real constraints and triggers: creation, source link, remembered name, request retry, duplicate prevention, unchanged selections and access checks. All synthetic data was rolled back. No real imported player has been added on the user's behalf. Demo freshness and whitespace checks passed.

This publication also includes the previously prepared .369 club-association screen changes, whose database change was already applied and verified on 14 November. City retains NDCA as its shared association and T20 remains separate.
