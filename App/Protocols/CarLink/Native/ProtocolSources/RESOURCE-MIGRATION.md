# Resource migration (Build007)

Original OpenXPlay.org resources restored byte-for-byte from the supplied archive; see ResourceProvenance.json, LICENSE, NOTICE, THIRD-PARTY-LICENSES.md. Powered by OpenXPlay. https://github.com/OpenXPlay/OpenXPlay-Stream

Only the two existing placeholder include paths were relocated in production Rust code. Test-only vectors were moved to test-fixtures and test paths corrected. The auth.properties data are upstream deterministic synthetic test vectors (not device credentials); never use them for real authentication. No Kotlin implementation, new codec logic or new placeholder policy imported.
