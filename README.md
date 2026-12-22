# Nib
Handwriting notebook for iPad with a Claude button that reads the page only when tapped.
Claude reaches it as a connector through the small Cloudflare Worker in `server/`. Each iPad makes its own private key; no key belongs in this repo.
GitHub Actions builds an unsigned IPA and takes simulator screenshots on every push.
