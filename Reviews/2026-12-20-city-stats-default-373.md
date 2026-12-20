# City’s opening stats view — .373

Newcastle City now has the shared `default_grade: senior_totals` stats preference. A fresh opening selects All senior grades — totals, covering 1st–4th Grade, with the existing NDCA Competition setting combining limited overs and long form. T20 stays separate. Staff can select an individual grade or All grades; refresh, mode changes and browser history retain that explicit choice. Fresh section entry uses the saved default again.

Club Admin can change Default grades within Stats setup. This uses the existing club settings and authorised on-demand response, without a new request or club-specific client code. Other clubs retain their current opening view. The optional field is strictly validated; older clients preserve the saved grade preference when saving format settings. Revision checks, admin-only writes, uncertain-save retry and scope restrictions are retained.

Validation:

- 86 model, UI, database settings and generated-demo checks passed, including fresh entry, individual grades, All grades, refresh, Back/Forward, T20, retries and other-club defaults.
- JavaScript syntax, whitespace and generated-demo freshness checks passed.
- Migration `20261220083952_season_stats_default_grade` applied successfully. The local file matches the applied migration version.
- The authenticated public RPC passed the live synthetic settings test, including the new grade default and legacy retry compatibility. All synthetic data rolled back.
- City’s existing settings were updated from revision 1 to 2 under the same settings lock and an exact revision/content check. Format settings and NDCA override were retained; no fixture, scorecard, selection or player data was changed.
- Security advisor review found no warnings against the changed stats function. The existing private stats tables retain their intentional [RLS without direct-access policies](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy); authenticated direct table access is denied in the tests. Function grants were asserted unchanged. Existing unrelated executable-definer and password-protection notices remain outside this preference change.

Live app verification:

- App commit `b4bd76a2958faa42ea56e31a913afa73801a9a45` deployed successfully in [Pages run 50603360766](https://github.com/smid00771/batting-development-platform/actions/runs/50603360766).
- Checked the actual delivered fictional demo on desktop and at 390px. Saved the new default through Stats setup, selected 2nd Grade, confirmed refresh retains that choice, then closed and reopened stats: All senior grades — totals was selected again with Competition. The phone setup control and individual grade menu remain usable.
- City’s production setting was verified separately in the database. Browser checks used fictional demo records only.
