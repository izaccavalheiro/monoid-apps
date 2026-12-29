# Privacy forms of the app stores

Apple and Google ask what your app collects, including what the libraries in it collect. This page gives the answers for
the Monoid SDK alone. **You answer for your whole app**: add what your own code and your other libraries collect.

This is not legal advice. Points a lawyer should confirm are marked, and listed at the [end](#not-settled-yet). Written on
2026-12-28 from [Apple's](https://developer.apple.com/app-store/app-privacy-details/) and
[Google's](https://support.google.com/googleplay/android-developer/answer/10787469) pages. Check them again before you
submit, because both forms change.

## Apple: App Privacy, in App Store Connect

"Do you or your third-party partners collect data from this app?" **Yes.** Choose two types of data:

| Data type | Why |
| --- | --- |
| Usage Data → **Product Interaction** | Screens, sessions, custom events and time in the app |
| Location → **Coarse Location** | The country. Your app does not read the location; Monoid derives the country from the connection |

For each of the two:

| Question | Answer |
| --- | --- |
| Purpose | **Analytics** only |
| Linked to the user's identity? | **No** (a lawyer should confirm) |
| Used for tracking? | **No**. Monoid links nothing with other companies' data and gives nothing to data brokers |

The SDK alone needs no App Tracking Transparency prompt.

**Privacy manifest.** The Swift package brings its own. For React Native, Capacitor and Flutter, copy the entries of
[PrivacyInfo.xcprivacy](../Sources/Monoid/PrivacyInfo.xcprivacy) into your app's.

## Google: Data safety, in Play Console

Under **App content → Data safety**:

| Question | Answer |
| --- | --- |
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all collected data encrypted in transit? | **Yes** for Monoid: the SDK sends over HTTPS |
| Do you provide a way for users to request that their data is deleted? | Answer for your whole app, see [below](#requests-to-delete) |

Choose two types of data:

| Data type | Why |
| --- | --- |
| App activity → **App interactions** | Screens, sessions, custom events and time in the app |
| Location → **Approximate location** | The country. Google asks for it also when it is inferred from the IP address |

For each of the two:

| Question | Answer |
| --- | --- |
| Collected or shared? | **Collected.** Not shared: Monoid processes the data for you, as a service provider |
| Processed ephemerally? | **No.** The results are stored |
| Required, or can users choose? | **Users can choose**, only if everybody can refuse in your app, whatever their country or phone. Otherwise **required** |
| Why is it collected? | **Analytics** only |

To let people refuse, call `setEnabled(false)`, or set `consent` to required and pass on their answer with `setConsent`.

### Requests to delete

Monoid stores nothing that tells you which records belong to one person, so you cannot delete one person's records. You can
delete a range of dates, for one country if you like, in the dashboard. Single records are deleted by themselves after 90
days. The daily totals that stay, for up to 730 days, hold no record of anybody.

## What changes the answers

| If you | Then |
| --- | --- |
| Turn on `activityCounts` or `persistQueue` | The types stay the same. Both write to your app's storage on the phone, so say so in your privacy policy and ask your lawyer about consent |
| Put a name, an email address or a customer number in a screen or event name | Don't. You would have to declare that data too, as linked to the user. The SDK masks what looks like an ID, but it cannot recognise a name |
| Send an amount of money or a health value with an event | You may have to declare that type of data too, such as purchases or health |
| Show your website inside the app, with the web tracker or others on it | Add what the website collects |
| Use other libraries | Add what they collect |

## For your privacy policy

Adapt this to your app:

> We use Monoid, a service operated from Brazil (https://monoid.website/privacy), to count how our app is used: which
> screens are opened, how long the app is on screen, and events such as a finished order. Monoid receives the platform,
> the type of device, the major version of the operating system, the app's version and language, and derives your country
> from your connection. It does not store your IP address and does not read an advertising identifier. Each session gets a random
> number, so sessions are counted, not people. Single records are deleted after 90 days.

With `persistQueue` on, add:

> Events that could not be sent are kept on your device for up to 24 hours, with the random number of their session.

With `activityCounts` on, add:

> The app keeps on your device the last day you used it, the week you first used it and its version, to count active
> users.

Say also how to refuse, and on which legal basis you rely.

## Not settled yet

A lawyer has not answered these. Until then, take the careful reading if you are in doubt.

1. **"Linked to the user" (Apple).** Monoid stores a value made from the session's random number. It changes every day, and
   nobody can link it to a person or to the next session. But Apple says that "personal data" under privacy law counts as
   linked, and European law may see even such a value as personal data.
2. **Identifiers (Google).** "Device or other IDs" covers identifiers of a device, a browser or an app. The random number
   belongs to one session and is replaced at the next, so we do not count it as one.
3. **Technical details.** Platform, versions and language have no type of their own in either form. We treat them as part of
   the two types above. Apple also has "Other Data" for what fits nowhere else.
4. **Consent.** Whether the SDK needs consent depends on your countries and on the options you turn on.
