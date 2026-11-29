# Vendored libraries

- `supabase-js-2.119.2.js`: `package/dist/umd/supabase.js` from the npm tarball
  `@supabase/supabase-js@2.119.2`, unmodified. The tarball matched the registry integrity
  `sha512-4HvF4G2DwdqjmwPBpz9RHnXWfdK0wSkw4yBhxe64CdeF8gdxsTF9WZuHFuNWtQnHllq71ZDyAghr4Q8nC0m/NA==`.
  (Upgraded from 2.45.4 on 2026-11-29: bundled auth-js 2.65.0 had advisory GHSA-8r88-6cj9-9fh5, low.)
  Served from our own origin so a CDN compromise cannot inject code (see CSP in index.html).

To upgrade: download the new tarball from registry.npmjs.org, check its `integrity`, copy the
same file, update the `<script src>` in index.html.
