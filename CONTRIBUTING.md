# Maintaining Relay Music

The English edition is in `src/en`, the Polish edition in `src/pl`. Keep functional changes synchronized across both editions; keep all user-facing text localized. The updater and launch script live in `common`. Release ZIPs contain only a legacy compatibility command and an app directory containing the graphical launcher.

## Before publishing

1. Update both editions and increment `VERSION` using semantic stable numbers, for example `0.2.5`.
2. Commit the changes and review the diff. Never commit runtime settings or diagnostics.
3. Run **Actions → Build and publish Relay Music → Run workflow** on the default branch. The workflow parses all PowerShell scripts, runs both UI simulation and isolated PowerShell tests on Windows, builds English and Polish ZIPs with checksums, and creates the GitHub Release. It refuses to overwrite an existing version.
4. Verify the Release page has both ZIPs and both checksum files. Test the portable install and update on a real Windows PC before recommending the release.

Alternative: push a tag `vX.Y.Z` that exactly matches VERSION; it triggers the same workflow.

For local builds (Windows PowerShell):
```powershell
& scripts/build-launcher.ps1
& scripts/test-launcher.ps1
python scripts/package.py --repository OWNER/Relay-Music
```

This produces `dist/Relay-Music-vX.Y.Z-EN.zip` and `-PL.zip` plus SHA-256 sidecars. The packaged configuration points to the chosen repository. Forks must set their own repository when building. Do not republish a version with different bytes. The GitHub account and release publishing permissions are the trust boundary for automatic updates; protect maintainer accounts with MFA and avoid exposing publishing credentials.

For local tests:
```sh
node src/en/tests/ui.test.cjs
node src/pl/tests/ui.test.cjs
```

The `pairing.test.ps1` and `art-candidate.test.ps1` suites are isolated Windows PowerShell tests. They do not connect to Apple Music or modify real settings. UI simulation and CI do not replace manual end-to-end testing against Apple Music/Tailscale.
