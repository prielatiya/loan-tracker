# Vendored libraries

- `supabase-js-2.45.4.js`: `package/dist/umd/supabase.js` from the npm tarball
  `@supabase/supabase-js@2.45.4`, unmodified. The tarball matched the registry integrity
  `sha512-E5p8/zOLaQ3a462MZnmnz03CrduA5ySH9hZyL03Y+QZLIOO4/Gs8Rdy4ZCKDHsN7x0xdanVEWWFN3pJFQr9/hg==`.
  Served from our own origin so a CDN compromise cannot inject code (see CSP in index.html).

To upgrade: download the new tarball from registry.npmjs.org, check its `integrity`, copy the
same file, update the `<script src>` in index.html.
