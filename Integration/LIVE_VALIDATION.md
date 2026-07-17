# Live Komga validation

Date: 2026-07-15  
Server: `https://komga.kirantheram.com`

## Results

- Trusted HTTPS connection: passed.
- Authentication and temporary API-key creation/deletion: passed.
- Required `PAGE_STREAMING` role: present.
- Library listing: passed (5 libraries).
- Collection listing: passed (3 collections).
- Readlist listing: passed (0 readlists currently present).
- Series listing and pagination metadata: passed (245 series).
- Series-filtered book listing: passed.
- Page manifest: passed on a 47-page book.
- Zero-based page streaming: passed (`200`, `image/jpeg`, non-empty response).
- Read-progress `PATCH`: passed using an existing checkpoint; page and completion state remained unchanged.

Both temporary API keys created for this validation were deleted. No server password or API key was written into the project.

## Remaining live checks

- Run the app UI in an iOS 26 simulator and complete onboarding through the form.
- Exercise a downloaded book across force-quit/relaunch.
- Complete a book offline, reconnect, and verify the queued completion.
- Repeat from a physical iPhone and iPad signed into the intended iCloud account.
