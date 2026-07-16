# Third-party notices

The release build bundles the AI Designer's JavaScript dependencies into `dist/server.mjs` so the installed plugin can start without `node_modules` or a network connection.

Each build also generates:

- `dist/server.mjs.LEGAL.txt`, containing legal comments preserved by esbuild.
- `dist/THIRD_PARTY_LICENSES.txt`, containing the package name, version, declared license, and bundled packages' available license / notice files.

These notices apply only to the bundled third-party components. The project's own source remains under the license in `../LICENSE`.
