# Sketchfab models in MacPoly

Choose **Sketchfab** in the Library. The initial list contains local records from earlier downloads. Use **Search Sketchfab** to send the current search and category to Sketchfab. **Next Page** requests another page and **Show Local** returns to the offline index. Searching public models works without an account.

## Connecting your account

Choose **Connect Sketchfab**, then **Get My API Token**. Sign in on [Sketchfab’s account settings page](https://sketchfab.com/settings/password) and paste your personal API token into the secure field in MacPoly. The field takes a token, never your password. Treat the token as a secret with access to your Sketchfab account. Keep it out of chat, MCP parameters, scripts, projects and shared screenshots.

MacPoly verifies the token against the current user endpoint before saving it in your Mac’s Keychain. Choose **Sketchfab Account** and **Disconnect** to remove MacPoly’s Keychain entry. Disconnecting leaves existing projects and downloads intact. To revoke a token at its source, use your Sketchfab account settings.

[Sketchfab’s Download API](https://sketchfab.com/developers/download-api) requires each user to authenticate. MacPoly uses individual API tokens as described in the [Data API](https://sketchfab.com/developers/data-api/v3), with no shared application account. [Sketchfab recommends OAuth for integrations](https://sketchfab.com/developers/guidelines). This implementation uses the personal token workflow. Access remains subject to [Sketchfab’s terms](https://sketchfab.com/terms), the account’s permissions and request limits.

## Crediting creators

Models are provided by Sketchfab. Only unrestricted, downloadable models under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) or [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) are included. MacPoly checks the [license identifiers](https://api.sketchfab.com/v3/licenses) and checks the license again against the model page metadata before downloading. The mature-content filter is always enabled.

Follow [Sketchfab’s attribution guidelines](https://sketchfab.com/developers/download-api/guidelines) when sharing. Keep the creator’s username, Sketchfab model link and license link accessible to everyone who receives the work. **Model Credits** collects the credits. Include them in your published project or its credits screen, and describe any changes you made. A separate credits file only helps if it reaches your audience.

## Transfers and local data

- MacPoly sends credentials only to `api.sketchfab.com` for user verification and to request a model download. These requests reject redirects. The [temporary download link](https://sketchfab.com/developers/download-api/downloading-models) is used immediately in a separate unauthenticated session. It stays out of catalog records, projects and error messages.
- Search requests ask for 24 records. Local checks can remove additional results. MacPoly limits the advertised model to two million faces, four million vertices and a 256 MiB transfer. The transfer must also fit the size shown for that entry. Physical dimensions remain unknown until import.
- MacPoly prefers a self-contained GLB. A glTF ZIP can supply a single scene with local buffers and images. The importer only stages referenced resources under generated filenames, with a 256 MiB sidecar budget. Remote references, parent paths and unsupported files are rejected.
- A successful import saves a small validated record under `~/Library/Caches/MacPoly/Sketchfab/v1` and a native package in the shared online asset cache. Local browsing reads metadata without calling the search API. Preview images may need network access. Cache eviction can remove records or models. Objects already added to projects remain available.
- The revision is a fingerprint of the public model identity, title, author, publication timestamp, license and geometry counts. Sketchfab search does not supply a content hash. The fingerprint cannot detect replacements that preserve those fields.

## Verification

Run `PolyJobsTests/SketchfabProviderTests` for offline metadata, license, URL, token format and ZIP tests. Set `MACPOLY_SKETCHFAB_LIVE=1` in the test environment to exercise public search and resolve an exact ID by checking its detail record against a search scoped to the author. The tests do not read Keychain credentials or perform authenticated downloads.
