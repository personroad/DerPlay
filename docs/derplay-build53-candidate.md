# DerPlay Build53 candidate

Focused fix: allow the OpenCfMoto generic EasyConn bridge to accept valid portrait negotiated canvases. The shared validator enforces 240–4096 per edge, even dimensions and a maximum 3840×2160 total pixel budget. Specifically covers the user's logged 1072×2336 negotiation. All existing named vehicle profiles and unrelated outputs remain unchanged. See `BUILD53-DELIVERY.md`.
