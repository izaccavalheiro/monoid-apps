# Releasing the SDKs

All SDKs are released together, under one version. **A published version can never be replaced** on Maven Central, npm or
pub.dev, so a mistake costs a new version. Type passwords, codes and passphrases only at the prompts of these tools.

## Before

1. Set the version in every file that names it, and describe it in `flutter/CHANGELOG.md`.
   `node scripts/check-versions.mjs 0.1.0` says which places differ. Then run `npm install` in `js/`, for its lock file.
2. Run the tests of every SDK ([README](../README.md#development)). The iOS ones need a Mac.
3. Merge to `main`, and release from a clean checkout of it: `git status` shows nothing.

The commands below use `0.1.0`. Start with Android: its upload can still be dropped after it was checked.

## Android: Maven Central

Published as `website.monoid:monoid`. Needs a [Central](https://central.sonatype.com) account that owns the namespace
`website.monoid`, and a GPG key.

**The key, once.** Choose RSA (sign only) with 3072 bits or more. Central checks the primary key only, so add no signing subkey.

```bash
gpg --full-generate-key
gpg --list-secret-keys --keyid-format long                         # the ID follows "rsa3072/"
gpg --keyserver keyserver.ubuntu.com --send-keys KEY_ID            # public: Central looks it up there
gpg --export-secret-keys --armor KEY_ID > monoid-release-key.asc   # the backup: keep it offline, never in Git
```

The name and email address you give the key become public.

**Each release**, with Gradle 9.5, JDK 17 and the Android SDK (`JAVA_HOME` and `ANDROID_HOME` point to them):

```bash
cd android
gradle :monoid:testDebugUnitTest :monoid:lintRelease
gradle :monoid:centralBundle -Psigning.gnupg.keyName=KEY_ID
```

1. At [central.sonatype.com](https://central.sonatype.com/publishing), choose **Publish Component** and upload
   `android/monoid/build/monoid-0.1.0-central.zip`. This publishes nothing yet, and needs no token.
2. Wait for **Validated**. On an error, choose **Drop**, fix it and upload again.
3. Choose **Publish**.

## React Native and Capacitor: npm

Needs an npm account in the organization `monoid-analytics`, with two-factor login. `app-core` goes first, because the
other two install it. Each command builds and tests again before it publishes.

```bash
cd js
npm ci
npm login
npm publish -w app-core
npm publish -w react-native
npm publish -w capacitor
```

Add `--dry-run` to see what a command would publish.

## Flutter: pub.dev

Needs a Google account, which becomes the package's uploader. The first release also takes the name `monoid`.

```bash
cd flutter
flutter analyze && flutter test
dart pub publish --dry-run
dart pub publish
```

## iOS: a Git tag

Swift Package Manager reads the version from the tag, so there is nothing to upload. Tag last, on the commit that the
other packages came from:

```bash
git tag -s 0.1.0 -m "Monoid SDKs 0.1.0"
git push origin 0.1.0
```

`-s` signs with your GPG key; tell Git which one with `git config user.signingkey KEY_ID`. GitHub shows the tag as verified
once the public key is in your GitHub account.

## After

1. Install each package in a new project by following the README, and send a first screen.
2. In the README, change the status of each platform, remove "not on npm yet" and the like, and add the Gradle line:
   `implementation("website.monoid:monoid:0.1.0")`.
3. Tell Monoid's repository, whose dashboard still says that the SDKs are not published.
