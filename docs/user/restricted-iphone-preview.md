# Bundle 16: restricted personal iPhone preview

Status: proposed engineering increment, not device acceptance. Scope: Sponsor's own iPhone, iOS 16 or later, interface only. Bundle 15 remains authoritative for no production release, no distribution to others, no camera/scientific activation, no final stack lock, no OEM integration, no additional spend. B14 rows stay NOT_TESTED unless a device result is recorded with evidence (B19 recorded the Bundle 16 Sponsor check: validation/b16/iphone_device_results.json). Do not use for real observations, measurements or medical use. No Android changes or PR #17 changes.

## Build and secure delivery

Foundation CI builds and inspects the ARM64 iPhoneOS unsigned candidate in its existing Intel macOS job; no plaintext IPA artifact is uploaded. The manual workflow Restricted iPhone personal preview is intended only after Sponsor approves and merges this bundle, from reviewed main. Public repository artifacts are accessible to readers, so it uploads only age-encrypted ciphertext, retained one day. The public recipient is not confidential; the private identity never leaves the Sponsor's PC. No Apple account credentials, signing certificate or provisioning profile in GitHub. This is not a production-signed IPA; installation and signing through AltStore remain unverified. Build and encryption checks do not prove security or reproduce the same binary across runs. Homebrew resolves age at runtime; version is logged; dependency review remains outstanding. No paid runner, membership or service required by design; stop if billing is requested.

## Windows preparation (PowerShell)

Install age from official instructions (https://github.com/FiloSottile/age). Open a fresh PowerShell after installation:

    winget install --id FiloSottile.age --exact
    New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\MicroAstraPreview"
    Set-Location "$env:LOCALAPPDATA\MicroAstraPreview"
    age-keygen -o identity.txt
    age-keygen -y identity.txt

Do not overwrite or share identity.txt or its contents. Keep it in your personal user directory, not a shared or synced folder; protect the Windows account and retain a secure local backup if desired. Copy only the age1... public recipient. In GitHub Actions select Restricted iPhone personal preview, Run workflow, main, paste recipient and confirm personal-only use. Verify the reviewed commit and successful run; download and extract its encrypted artifact into this directory (do not download or run an unknown IPA). Decrypt:

    age -d -i identity.txt -o MicroAstra.ipa MicroAstra.ipa.age
    Get-FileHash -Algorithm SHA256 MicroAstra.ipa

Compare the hash to the exact run's Encrypt the exact package step. Stop on mismatch or decryption failure. Avoid overwriting an existing IPA; remove it or choose a fresh directory first. Delete the encrypted artifact from GitHub after download if desired.

## Personal signing and installation

Follow current official AltStore Classic Windows instructions: https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows . Use official downloads only; use your own Apple Account locally, never in chat or GitHub. Connect unlocked iPhone to Windows via USB, approve Trust This Computer only on your own trusted PC, install AltStore Classic using AltServer, enable Developer Mode as required, and restart/confirm. Developer Mode increases exposure to locally installed development software; turn it off when finished. Do not disable antivirus or bypass OS security checks. Transfer the verified IPA privately to the iPhone Files app (e.g. your own trusted iCloud Drive, remove after use), open AltStore Classic My Apps, tap + and select the IPA. If rejected, retain the error and stop; no jailbreak or untrusted certificate. Free personal provisioning generally expires after 7 days, subject to app limits; refresh via AltServer if continuing, or delete preview and deactivate Developer Mode when done. Apple reference: https://developer.apple.com/help/account/basics/about-your-developer-account/ . This route is a proposed third-party signing method, not Apple-endorsed MicroAstra distribution.

## Sponsor device check (all initially NOT_TESTED)

Record date, exact source SHA, IPA hash, device model and iOS version (no serial, Apple ID or UDID), AltStore version, and each outcome PASS/FAIL/NOT_TESTED:
- Personal signing and installation; app icon visible.
- Cold launch, home and return from background; no crash.
- Microscope and Telescope synthetic displays and display-only controls; labels and limitations remain clear.
- Laboratory and Settings; navigation and back transitions; temporary notes clearly indicated.
- No camera permission prompt or live camera; no scientific capture/processing or measurements. If any unexpected prompt or scientific function occurs, deny permission, stop and report.
- Text size, VoiceOver, contrast, touch and layout observations; no blanket accessibility claim.

No personal or scientific data required. Use synthetic demonstrations only. Record screenshots only after checking for personal details. A successful launch does not close scientific, device-wide, accessibility, regulatory, licensing, signing or production gates. Sponsor confirms restricted personal scope before dispatch; record actual results before physical preview closure. 

## Bundle 19 exception: Sponsor private pre-merge validation (5 December 2026)

The Sponsor explicitly instructed physical-device testing before merge. The same encrypted workflow now permits only the existing PR25 branch as an additional source, only for manual dispatch by the repository owner, with the exact reviewed 40-character commit SHA supplied and verified against the checked-out commit. No new branch, production release, third-party distribution, scientific acceptance or spend is authorised. Use the existing age public recipient and personal-only confirmation; the private identity stays local. This replaces the main-only delivery rule solely for PR25. The Debug camera may be used for private engineering validation; the Release camera remains disabled. Do not point the Telescope at the Sun. See the PR25 test script for live capture, stack and original preservation. The earlier B16 interface-only instructions are historical, not the B19 device test scope. The actual IPA hash and source SHA must be recorded from the successful dispatch. Do not test a superseded build.
